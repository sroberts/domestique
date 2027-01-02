package store

import (
	"context"
	"database/sql"
	"errors"

	"domestique/internal/zwift"
)

// RidePlan is a bike ride planned for a day: what to ride and how hard. A
// day has at most one, beside any lifting plan.
type RidePlan struct {
	// ID stays with the ride when it moves to another day; set on insert.
	ID          string `json:"id"`
	Date        string `json:"date"` // YYYY-MM-DD, athlete's local date
	Name        string `json:"name"`
	Kind        string `json:"kind"` // indoor | outdoor
	DurationMin int    `json:"duration_min"`
	TSS         int    `json:"tss"`       // 0 = no target
	Intensity   string `json:"intensity"` // recovery | endurance | tempo | threshold | vo2; "" = unsaid
	Notes       string `json:"notes"`
	// Route is the slug of the Zwift route to ride, or "", and Laps how many
	// times round it (0 with no route).
	Route string `json:"route"`
	Laps  int    `json:"laps"`
	// RouteInfo is that route's distance and climbing over those laps, looked
	// up when the plan is read.
	RouteInfo *zwift.Ride `json:"route_info,omitempty"`
	UpdatedAt int64       `json:"updated_at"`
}

const ridePlanCols = `id, date, name, kind, duration_min, tss, intensity, notes, route, laps, updated_at`

func scanRidePlan(sc interface{ Scan(...any) error }) (RidePlan, error) {
	var p RidePlan
	err := sc.Scan(&p.ID, &p.Date, &p.Name, &p.Kind, &p.DurationMin, &p.TSS, &p.Intensity, &p.Notes, &p.Route, &p.Laps, &p.UpdatedAt)
	if r, ok := zwift.Find(p.Route); ok {
		ride := r.Ride(p.Laps)
		p.RouteInfo = &ride
	}
	return p, err
}

func (s *Store) GetRidePlan(ctx context.Context, date string) (RidePlan, error) {
	p, err := scanRidePlan(s.db.QueryRowContext(ctx, `SELECT `+ridePlanCols+` FROM ride_plans WHERE date = ?`, date))
	if errors.Is(err, sql.ErrNoRows) {
		return p, ErrNotFound
	}
	return p, err
}

// PutRidePlan plans p for its date, replacing what that day had but keeping
// its ID. It returns the ride as stored.
func (s *Store) PutRidePlan(ctx context.Context, p RidePlan) (RidePlan, error) {
	_, err := s.db.ExecContext(ctx, `
		INSERT INTO ride_plans (date, name, kind, duration_min, tss, intensity, notes, route, laps, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(date) DO UPDATE SET name = excluded.name, kind = excluded.kind,
			duration_min = excluded.duration_min, tss = excluded.tss, intensity = excluded.intensity,
			notes = excluded.notes, route = excluded.route, laps = excluded.laps, updated_at = excluded.updated_at`,
		p.Date, p.Name, p.Kind, p.DurationMin, p.TSS, p.Intensity, p.Notes, p.Route, p.Laps, p.UpdatedAt)
	if err != nil {
		return RidePlan{}, err
	}
	return s.GetRidePlan(ctx, p.Date)
}

// MoveRidePlan moves the ride planned on from to the day to, keeping its ID.
// It fails with ErrNotFound when from has none, and ErrTaken when to has one.
func (s *Store) MoveRidePlan(ctx context.Context, from, to string, now int64) (RidePlan, error) {
	if err := s.movePlan(ctx, "ride_plans", from, to, `, updated_at = ?`, now); err != nil {
		return RidePlan{}, err
	}
	return s.GetRidePlan(ctx, to)
}

// RidePlanByID finds a planned ride by its ID.
func (s *Store) RidePlanByID(ctx context.Context, id string) (RidePlan, error) {
	p, err := scanRidePlan(s.db.QueryRowContext(ctx, `SELECT `+ridePlanCols+` FROM ride_plans WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return p, ErrNotFound
	}
	return p, err
}

// movePlan moves table's row from one date to another inside one
// transaction; extra and args add to the SET clause.
func (s *Store) movePlan(ctx context.Context, table, from, to, extra string, args ...any) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }() // a no-op after Commit
	var n int
	if err := tx.QueryRowContext(ctx, `SELECT count(*) FROM `+table+` WHERE date = ?`, to).Scan(&n); err != nil {
		return err
	}
	if n > 0 && from != to {
		return ErrTaken
	}
	res, err := tx.ExecContext(ctx, `UPDATE `+table+` SET date = ?`+extra+` WHERE date = ?`, append(append([]any{to}, args...), from)...)
	if err != nil {
		return err
	}
	if k, _ := res.RowsAffected(); k == 0 { // SQLite always reports it
		return ErrNotFound
	}
	return tx.Commit()
}

func (s *Store) DeleteRidePlan(ctx context.Context, date string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM ride_plans WHERE date = ?`, date)
	return err
}

// RidePlansBetween lists the rides planned from one date to another
// (YYYY-MM-DD, inclusive), soonest first.
func (s *Store) RidePlansBetween(ctx context.Context, from, to string) ([]RidePlan, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT `+ridePlanCols+` FROM ride_plans WHERE date >= ? AND date <= ? ORDER BY date`, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []RidePlan{}
	for rows.Next() {
		p, err := scanRidePlan(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}
