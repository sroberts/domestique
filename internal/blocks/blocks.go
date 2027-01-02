// Package blocks follows time blocks booked for Domestique's plans in a
// calendar app on the Outpost event bus (docs/bus.md): when the athlete
// drags a block for a planned ride or session to another day, the plan
// moves with it.
package blocks

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"domestique/internal/auth"
	"domestique/internal/bus"
	"domestique/internal/store"
)

// Moved is the one event Domestique subscribes to.
const Moved = "outpost.span.block.moved"

// Follower acts on block.moved.
type Follower struct {
	Store *store.Store
	Loc   *time.Location // the athlete's zone: which day a timed block is on
	App   string         // our own name on the bus, the source.app of our blocks
	Log   *slog.Logger
	Now   func() time.Time // nil means time.Now
}

type blockData struct {
	Source struct {
		App string `json:"app"`
		ID  string `json:"id"`
	} `json:"source"`
	AllDay bool   `json:"all_day"`
	Start  string `json:"start"`
	RRule  string `json:"rrule"`
}

// Handle moves the plan a block.moved names to the block's new day. It acts
// only for the user Domestique publishes as, on its own plans, for one-off
// blocks, and only on plans and days from today on: history stays put. A
// day that already has a plan of the kind is left alone. Every other event
// is acknowledged and ignored.
func (f *Follower) Handle(ctx context.Context, e bus.Event) error {
	if e.Type != Moved+".v1" || e.App != "span" {
		return nil // another version, or not from Span (§19 rule 4)
	}
	user, err := f.Store.BusUser(ctx)
	if err != nil {
		return err
	}
	if user == "" || e.OutpostUser != user {
		return nil // someone else's block (§19 rule 2)
	}
	var d blockData
	if err := json.Unmarshal(e.Data, &d); err != nil {
		f.Log.Warn("bus: block.moved unreadable", "id", e.ID, "err", err.Error())
		// Redelivering can't make it readable. The reason names no contents.
		e.Refuse("block.moved.v1 data is not the JSON object this app reads")
		return nil
	}
	if d.Source.App != f.App || d.RRule != "" {
		return nil // another app's block, or a series: no one day to move to
	}
	day, ok := f.day(d)
	if !ok {
		return nil
	}
	now := time.Now
	if f.Now != nil {
		now = f.Now
	}
	today := now().In(f.Loc).Format(time.DateOnly)

	var from string
	switch {
	case strings.HasPrefix(d.Source.ID, "ride-"):
		p, err := f.Store.RidePlanByID(ctx, d.Source.ID)
		if errors.Is(err, store.ErrNotFound) {
			return nil
		} else if err != nil {
			return err
		}
		from = p.Date
	case strings.HasPrefix(d.Source.ID, "lift-"):
		p, err := f.Store.LiftPlanByID(ctx, d.Source.ID)
		if errors.Is(err, store.ErrNotFound) {
			return nil
		} else if err != nil {
			return err
		}
		from = p.Date
	default:
		return nil
	}
	if from == day || from < today || day < today {
		return nil // already there (so a move we caused doesn't loop), or history
	}
	if strings.HasPrefix(d.Source.ID, "ride-") {
		_, err = f.Store.MoveRidePlan(ctx, from, day, now().UnixMilli())
	} else {
		_, err = f.Store.MovePlan(ctx, from, day)
	}
	switch {
	case errors.Is(err, store.ErrTaken), errors.Is(err, store.ErrNotFound):
		f.Log.Info("bus: plan not moved", "plan", d.Source.ID, "to", day, "why", err.Error())
		return nil
	case err != nil:
		return err
	}
	f.Log.Info("bus: plan moved with its block", "plan", d.Source.ID, "from", from, "to", day)
	return nil
}

// day is the block's day in the athlete's zone.
func (f *Follower) day(d blockData) (string, bool) {
	if d.AllDay {
		t, err := time.Parse(time.DateOnly, d.Start)
		return t.Format(time.DateOnly), err == nil
	}
	t, err := time.Parse(time.RFC3339, d.Start)
	if err != nil {
		return "", false
	}
	return t.In(f.Loc).Format(time.DateOnly), true
}

// Recorder notes the first user, and the address, of requests the login
// gateway vouched for: the owner card events and notifications are for
// when DOMESTIQUE_OWNER doesn't say, and where cards link.
type Recorder struct {
	Store   func() *store.Store // nil until the store is open
	Fixed   string              // DOMESTIQUE_PUBLIC_URL, which wins when set
	Log     *slog.Logger
	mu      sync.Mutex
	settled bool // an owner is recorded: later users change nothing
	origin  string
}

// Wrap records the first verified request's user as the owner, if there is
// none, and each request's origin when it changes. It goes inside the
// gateway's middleware.
func (rc *Recorder) Wrap(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if u, ok := auth.UserFrom(r.Context()); ok && u.Verified && u.Username != "" {
			rc.saw(context.WithoutCancel(r.Context()), u.Username, rc.originOf(r))
		}
		next.ServeHTTP(w, r)
	})
}

func (rc *Recorder) saw(ctx context.Context, user, origin string) {
	rc.mu.Lock()
	settled, same := rc.settled, origin == rc.origin
	rc.mu.Unlock()
	st := rc.Store()
	if settled && same || st == nil {
		return
	}
	if !settled {
		claimed, err := st.ClaimBusUser(ctx, user)
		if err != nil {
			rc.Log.Warn("recording the gateway's user", "err", err.Error())
			return
		}
		if claimed {
			rc.Log.Info("owner recorded: the first user through the gateway; events and notifications are theirs. Set DOMESTIQUE_OWNER to change it", "owner", user)
		}
	}
	if err := st.SetBusIdentity(ctx, "", origin); err != nil {
		rc.Log.Warn("recording the gateway's address", "err", err.Error())
		return
	}
	rc.mu.Lock()
	rc.settled, rc.origin = true, origin
	rc.mu.Unlock()
}

// originOf is the address the gateway served r at (X-Forwarded-Proto and
// X-Forwarded-Host), or "" when that isn't a plain origin.
func (rc *Recorder) originOf(r *http.Request) string {
	if rc.Fixed != "" {
		return strings.TrimSuffix(rc.Fixed, "/")
	}
	proto := r.Header.Get("X-Forwarded-Proto")
	host := r.Header.Get("X-Forwarded-Host")
	if host == "" {
		host = r.Host
	}
	if proto != "https" && proto != "http" {
		return ""
	}
	u, err := url.Parse(proto + "://" + host)
	if err != nil || host == "" || u.Host != host || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
		return ""
	}
	return proto + "://" + host
}
