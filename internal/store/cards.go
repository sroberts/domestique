package store

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Cards for the Outpost event bus (docs/bus.md): a small picture of each
// planned ride and strength session, published when it changes so a
// calendar can link time blocks to it and keep them on the right day.

// Card event names, relative to outpost.domestique. (outpost.toml's
// [bus].publishes lists the same two).
const (
	EventCardChanged = "card.changed"
	EventCardDeleted = "card.deleted"
)

// EventNames is every event Domestique publishes.
var EventNames = []string{EventCardChanged, EventCardDeleted}

// Sync state keys for the bus: who events are for (the owner) and where
// cards link, both learned from the login gateway unless configured.
const (
	KeyBusUser   = "bus:user"
	KeyBusOrigin = "bus:origin"
)

// Card statuses.
const (
	CardOpen   = "open"
	CardActive = "active"
	CardDone   = "done"
)

// Card is a planned workout as other apps on the bus see it.
type Card struct {
	ID     string `json:"id"`
	Kind   string `json:"kind"` // ride | strength
	Title  string `json:"title"`
	Status string `json:"status"`
	URL    string `json:"url,omitempty"`
	Date   string `json:"date"`
	// Minutes and Within ask a calendar for time for the workout (Span
	// proposes a slot): its planned length, outside working hours.
	Minutes int    `json:"minutes,omitempty"`
	Within  string `json:"within,omitempty"`
	Version int64  `json:"version,omitempty"`
}

// Estimating a strength session's length from its template: each set takes
// setSeconds plus the exercise's rest, rounded up to five minutes, between
// minSession and maxSession.
const (
	setSeconds = 45
	minSession = 15
	maxSession = 180
)

// sessionMinutes estimates how long a template takes.
func sessionMinutes(exs []Exercise) int {
	secs := 0
	for _, e := range exs {
		secs += len(e.Sets) * (setSeconds + max(e.RestSeconds, 0))
	}
	m := (secs + 5*60 - 1) / (5 * 60) * 5
	return min(max(m, minSession), maxSession)
}

// rideSports and strengthSports are the activities that do a plan.
var (
	rideSports     = []any{"ride", "virtual_ride"}
	strengthSports = []any{"strength"}
)

// FlushCards turns what the triggers noted into outbox events, in one
// transaction: workouts recorded on a day re-mark that day's plans, then
// each marked plan whose card differs from the last one sent is queued. A
// plan from before yesterday that never had a card gets none, so old plans
// aren't replayed onto the bus. loc decides which day a workout counts for.
func (s *Store) FlushCards(ctx context.Context, loc *time.Location) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }() // a no-op after Commit

	ats, err := column[int64](ctx, tx, `SELECT at FROM activity_dirty`)
	if err != nil {
		return err
	}
	days := map[string]bool{}
	for _, at := range ats {
		days[time.UnixMilli(at).In(loc).Format(time.DateOnly)] = true
	}
	for d := range days {
		if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO card_dirty (id)
			SELECT id FROM ride_plans WHERE date = ? UNION SELECT id FROM plans WHERE date = ?`, d, d); err != nil {
			return err
		}
	}
	ids, err := column[string](ctx, tx, `SELECT id FROM card_dirty`)
	if err != nil {
		return err
	}
	if len(ids) == 0 && len(ats) == 0 {
		return nil
	}
	var origin string
	if err := tx.QueryRowContext(ctx, `SELECT value FROM sync_state WHERE key = ?`, KeyBusOrigin).Scan(&origin); err != nil && !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	oldest := time.Now().In(loc).AddDate(0, 0, -1).Format(time.DateOnly)
	for _, id := range ids {
		if err := flushCard(ctx, tx, loc, id, origin, oldest); err != nil {
			return fmt.Errorf("card %s: %w", id, err)
		}
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM card_dirty; DELETE FROM activity_dirty`); err != nil {
		return err
	}
	return tx.Commit()
}

func flushCard(ctx context.Context, tx *sql.Tx, loc *time.Location, id, origin, oldest string) error {
	var (
		version int64
		last    string
	)
	err := tx.QueryRowContext(ctx, `SELECT version, body FROM cards WHERE id = ?`, id).Scan(&version, &last)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return err
	}
	c, ok, err := planCard(ctx, tx, loc, id, origin)
	if err != nil {
		return err
	}
	if !ok {
		if last == "" {
			return nil // never published, or already deleted
		}
		data, _ := json.Marshal(map[string]any{"id": id, "version": version + 1}) // plain values: can't fail
		return queueCard(ctx, tx, id, version+1, "", EventCardDeleted, data)
	}
	body, _ := json.Marshal(c) // strings only: can't fail
	if string(body) == last || (last == "" && c.Date < oldest) {
		return nil
	}
	c.Version = version + 1
	data, _ := json.Marshal(c)
	return queueCard(ctx, tx, id, c.Version, string(body), EventCardChanged, data)
}

// planCard builds the card for plan id, reporting false when it is gone.
func planCard(ctx context.Context, tx *sql.Tx, loc *time.Location, id, origin string) (Card, bool, error) {
	c := Card{ID: id, Status: CardOpen, Within: "outside"}
	var err error
	if strings.HasPrefix(id, "ride-") {
		c.Kind = "ride"
		err = tx.QueryRowContext(ctx, `SELECT date, name, duration_min FROM ride_plans WHERE id = ?`, id).Scan(&c.Date, &c.Title, &c.Minutes)
	} else {
		c.Kind = "strength"
		var exs string
		err = tx.QueryRowContext(ctx, `SELECT p.date, COALESCE(t.name, 'Strength'), COALESCE(t.exercises, '[]') FROM plans p
			LEFT JOIN templates t ON t.id = p.template_id WHERE p.id = ?`, id).Scan(&c.Date, &c.Title, &exs)
		if err == nil {
			var parsed []Exercise
			if json.Unmarshal([]byte(exs), &parsed) == nil {
				c.Minutes = sessionMinutes(parsed)
			}
		}
	}
	if errors.Is(err, sql.ErrNoRows) {
		return Card{}, false, nil
	}
	if err != nil {
		return Card{}, false, err
	}
	if c.Minutes < 5 || c.Minutes > 24*60 {
		c.Minutes = 0 // outside what a calendar takes: ask for nothing
	}
	if c.Minutes == 0 {
		c.Within = ""
	}
	if origin != "" {
		c.URL = origin + "/"
	}
	day, err := time.ParseInLocation(time.DateOnly, c.Date, loc)
	if err != nil {
		return Card{}, false, err
	}
	from, to := day.UnixMilli(), day.AddDate(0, 0, 1).UnixMilli()
	sports := rideSports
	if c.Kind == "strength" {
		sports = strengthSports
	}
	var n int
	q := `SELECT count(*) FROM activities WHERE start_at >= ? AND start_at < ? AND sport IN (?` + strings.Repeat(",?", len(sports)-1) + `)`
	if err := tx.QueryRowContext(ctx, q, append([]any{from, to}, sports...)...).Scan(&n); err != nil {
		return Card{}, false, err
	}
	if n > 0 {
		c.Status = CardDone
	} else if c.Kind == "strength" {
		// A session logged in the app: done once finished, active until then.
		var finished, started int
		if err := tx.QueryRowContext(ctx, `SELECT count(finished_at), count(*) FROM sessions WHERE started_at >= ? AND started_at < ?`,
			from, to).Scan(&finished, &started); err != nil {
			return Card{}, false, err
		}
		switch {
		case finished > 0:
			c.Status = CardDone
		case started > 0:
			c.Status = CardActive
		}
	}
	return c, true, nil
}

func queueCard(ctx context.Context, tx *sql.Tx, id string, version int64, body, name string, data []byte) error {
	now := time.Now().UnixMilli()
	if _, err := tx.ExecContext(ctx, `INSERT INTO cards (id, version, body, updated_at) VALUES (?,?,?,?)
		ON CONFLICT (id) DO UPDATE SET version = excluded.version, body = excluded.body, updated_at = excluded.updated_at`,
		id, version, body, now); err != nil {
		return err
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO outbox (event_id, at, name, object, data) VALUES (?,?,?,?,?)`,
		newEventID(), now, name, id, string(data))
	return err
}

func column[T any](ctx context.Context, tx *sql.Tx, q string) ([]T, error) {
	rows, err := tx.QueryContext(ctx, q)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []T
	for rows.Next() {
		var v T
		if err := rows.Scan(&v); err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

// newEventID is a random UUID (version 4), the CloudEvents id.
func newEventID() string {
	var b [16]byte
	_, _ = rand.Read(b[:]) // crypto/rand.Read never fails
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	h := hex.EncodeToString(b[:])
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

// ResyncCards marks every plan to be worked out again: on starting with the
// bus, so changes made while it was off go out, and when the address cards
// link to changes.
func (s *Store) ResyncCards(ctx context.Context) error {
	_, err := s.db.ExecContext(ctx, `INSERT OR IGNORE INTO card_dirty (id) SELECT id FROM ride_plans UNION SELECT id FROM plans`)
	return err
}

// ForgetCardChanges drops what the triggers noted, for a run without the
// bus: ResyncCards catches up when it is back.
func (s *Store) ForgetCardChanges(ctx context.Context) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM card_dirty; DELETE FROM activity_dirty`)
	return err
}

// ClaimBusUser makes user the owner if there is none yet, and reports
// whether it did. The first verified user stays the owner: one install
// holds one athlete, and a second Outpost user opening it must not take
// over whose events and notifications these are.
func (s *Store) ClaimBusUser(ctx context.Context, user string) (bool, error) {
	if user == "" {
		return false, nil
	}
	res, err := s.db.ExecContext(ctx, `INSERT INTO sync_state (key, value) VALUES (?, ?)
		ON CONFLICT(key) DO NOTHING`, KeyBusUser, user)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n == 1, err
}

// SetBusOwner makes user the owner whoever was before: DOMESTIQUE_OWNER,
// the operator's word, which wins over the first user seen.
func (s *Store) SetBusOwner(ctx context.Context, user string) error {
	return s.SetSyncState(ctx, KeyBusUser, user)
}

// SetBusIdentity records the gateway's user, if no owner is recorded yet,
// and the address it served us at. A new address re-links every card.
func (s *Store) SetBusIdentity(ctx context.Context, user, origin string) error {
	if _, err := s.ClaimBusUser(ctx, user); err != nil {
		return err
	}
	if origin == "" {
		return nil
	}
	old, err := s.SyncState(ctx, KeyBusOrigin)
	if errors.Is(err, ErrNotFound) {
		err = nil
	}
	if err != nil || old == origin {
		return err
	}
	if err := s.SetSyncState(ctx, KeyBusOrigin, origin); err != nil {
		return err
	}
	return s.ResyncCards(ctx)
}

// BusUser is the owner: the Outpost user events and notifications are for,
// or "" when DOMESTIQUE_OWNER is unset and the gateway hasn't said yet.
func (s *Store) BusUser(ctx context.Context) (string, error) {
	u, err := s.SyncState(ctx, KeyBusUser)
	if errors.Is(err, ErrNotFound) {
		return "", nil
	}
	return u, err
}

// Outgoing is one queued event.
type Outgoing struct {
	Seq    int64
	ID     string // CloudEvents id
	At     time.Time
	Name   string
	Object string
	Data   json.RawMessage
}

// Unsent returns up to n queued events, oldest first.
func (s *Store) Unsent(ctx context.Context, n int) ([]Outgoing, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT seq, event_id, at, name, object, data FROM outbox
		WHERE sent IS NULL ORDER BY seq LIMIT ?`, n)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Outgoing
	for rows.Next() {
		var (
			o    Outgoing
			at   int64
			data string
		)
		if err := rows.Scan(&o.Seq, &o.ID, &at, &o.Name, &o.Object, &data); err != nil {
			return nil, err
		}
		o.At, o.Data = time.UnixMilli(at).UTC(), json.RawMessage(data)
		out = append(out, o)
	}
	return out, rows.Err()
}

// MarkSent records that the bus has stored the event.
func (s *Store) MarkSent(ctx context.Context, seq int64) error {
	_, err := s.db.ExecContext(ctx, `UPDATE outbox SET sent = ? WHERE seq = ?`, time.Now().UnixMilli(), seq)
	return err
}

// PruneOutbox deletes events sent before sent, and gives up on events still
// unsent from before stale, returning how many of those it dropped.
func (s *Store) PruneOutbox(ctx context.Context, sent, stale time.Time) (int, error) {
	if _, err := s.db.ExecContext(ctx, `DELETE FROM outbox WHERE sent IS NOT NULL AND sent < ?`, sent.UnixMilli()); err != nil {
		return 0, err
	}
	res, err := s.db.ExecContext(ctx, `DELETE FROM outbox WHERE sent IS NULL AND at < ?`, stale.UnixMilli())
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected() // SQLite always reports it
	return int(n), nil
}

// Seen reports whether app's event id was handled already.
func (s *Store) Seen(ctx context.Context, app, id string) (bool, error) {
	var n int
	err := s.db.QueryRowContext(ctx, `SELECT count(*) FROM bus_seen WHERE app = ? AND event_id = ?`, app, id).Scan(&n)
	return n > 0, err
}

// MarkSeen records app's event id as handled.
func (s *Store) MarkSeen(ctx context.Context, app, id string) error {
	_, err := s.db.ExecContext(ctx, `INSERT OR IGNORE INTO bus_seen (app, event_id, at) VALUES (?,?,?)`, app, id, time.Now().UnixMilli())
	return err
}

// PruneSeen forgets events handled before before.
func (s *Store) PruneSeen(ctx context.Context, before time.Time) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM bus_seen WHERE at < ?`, before.UnixMilli())
	return err
}
