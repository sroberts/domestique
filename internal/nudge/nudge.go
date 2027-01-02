package nudge

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"time"

	"domestique/internal/push"
	"domestique/internal/store"
)

// Sender is what sends a notification: Outpost's push service.
type Sender interface {
	Send(ctx context.Context, m push.Message) (int, error)
}

// Nudger checks, once a minute, whether a nudge is due, and sends it.
type Nudger struct {
	API   http.Handler // the app's own handlers, unauthenticated, in-process
	Store *store.Store
	Push  Sender
	Loc   *time.Location
	Log   *slog.Logger
	// Owner is the Outpost user every nudge is sent to: they carry recovery
	// and sleep, and a message naming no one goes to everyone who can open
	// the app (service spec §20). "" means no owner is known yet, and
	// nothing is sent. Run needs it; Tick alone, with none, names no one.
	Owner func(context.Context) (string, error)

	mu      sync.Mutex
	asked   map[string]time.Time // when a slow check was last made, by kind
	to      string               // the owner this tick's nudges go to
	waiting bool                 // the wait for an owner has been logged
}

// Windows and pacing. A nudge outside its window is stale and isn't sent.
const (
	callFrom, callUntil = 5, 12 // the day's call, from 05:00 to noon
	bedLead             = 30 * time.Minute
	bedLate             = time.Hour // after Bed by, too late to say
	checkInAfter        = 5 * time.Minute
	checkInWithin       = 6 * time.Hour
	// How often the checks that do real work (the day's call, the bedtime
	// plan) are asked again while a nudge is waiting on them.
	slowEvery = 10 * time.Minute
)

// Run checks every minute until ctx ends, starting a minute in so startup
// has finished.
func (n *Nudger) Run(ctx context.Context) {
	if n.Owner == nil {
		n.Log.Error("nudges off: nothing says who they are for")
		return
	}
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		n.Tick(ctx, time.Now())
	}
}

// Tick sends whatever is due at now.
func (n *Nudger) Tick(ctx context.Context, now time.Time) {
	s := Load(ctx, n.Store)
	if !s.Any() || !n.addressed(ctx) {
		return
	}
	now = now.In(n.loc())
	if s.Call {
		n.call(ctx, now)
	}
	if s.Bedtime {
		n.bedtime(ctx, now)
	}
	if s.Evening {
		n.evening(ctx, now, s.EveningAt)
	}
	if s.CheckIn {
		n.checkIn(ctx, now)
	}
}

// addressed notes who this tick's nudges are for, and is false when that
// should be known and isn't: said once, then asked again each minute, so
// the nudges start when someone signs in.
func (n *Nudger) addressed(ctx context.Context) bool {
	if n.Owner == nil {
		return true
	}
	to, err := n.Owner(ctx)
	n.mu.Lock()
	defer n.mu.Unlock()
	n.to = to
	switch {
	case err != nil:
		n.Log.Warn("nudge: owner", "err", err.Error())
		return false
	case to != "":
		n.waiting = false
		return true
	case !n.waiting:
		n.waiting = true
		n.Log.Info("nudges held: no owner yet to send them to. Sign in through Outpost, or set DOMESTIQUE_OWNER")
	}
	return false
}

func (n *Nudger) loc() *time.Location {
	if n.Loc != nil {
		return n.Loc
	}
	return time.Local
}

// call sends the day's call once the morning's recovery is scored and the
// call is written.
func (n *Nudger) call(ctx context.Context, now time.Time) {
	day := now.Format("2006-01-02")
	if now.Hour() < callFrom || now.Hour() >= callUntil || n.sent(ctx, "call:"+day) || !n.slowDue("call", now) {
		return
	}
	var t struct {
		Recovery *struct {
			Date string `json:"date"`
		} `json:"recovery"`
		Readiness struct {
			Title   string `json:"title"`
			Pending bool   `json:"pending"`
		} `json:"readiness"`
	}
	if !n.get(ctx, "/v1/today", url.Values{"date": {day}}, &t) {
		return
	}
	if t.Recovery == nil || t.Recovery.Date != day || t.Readiness.Title == "" || t.Readiness.Pending {
		return // not scored yet, or the call is still being written
	}
	n.send(ctx, "call:"+day, push.Message{Title: "Today's call", Body: t.Readiness.Title, Path: "/", Tag: "call", TTL: 6 * 3600})
}

// bedtime sends Bed by half an hour before it, on the evening it's for.
func (n *Nudger) bedtime(ctx context.Context, now time.Time) {
	eve := now
	if now.Hour() < 4 { // after midnight, still last night's evening
		eve = now.AddDate(0, 0, -1)
	}
	date := eve.Format("2006-01-02")
	if (now.Hour() >= 4 && now.Hour() < 16) || n.sent(ctx, "bedtime:"+date) || !n.slowDue("bedtime", now) {
		return
	}
	var b struct {
		BedBy string `json:"bed_by"`
		Why   string `json:"why"`
	}
	if !n.get(ctx, "/v1/bedtime", url.Values{"date": {date}}, &b) || b.BedBy == "" {
		return
	}
	// Read against the evening, so "00:15" is after midnight.
	at, ok := clockOn(time.Date(eve.Year(), eve.Month(), eve.Day(), 18, 0, 0, 0, eve.Location()), b.BedBy)
	if !ok {
		return
	}
	// Close to the time, look again every minute rather than every ten.
	if now.Before(at.Add(-bedLead - slowEvery)) {
		return
	}
	n.slowAgain("bedtime")
	if now.Before(at.Add(-bedLead)) {
		return
	}
	if now.After(at.Add(bedLate)) {
		n.mark(ctx, "bedtime:"+date) // missed it: don't send a stale one
		return
	}
	n.send(ctx, "bedtime:"+date, push.Message{Title: "Bed by " + b.BedBy, Body: b.Why, Path: "/", Tag: "bedtime", TTL: 3600})
}

// evening asks for the evening log at the athlete's time, if it isn't
// logged yet.
func (n *Nudger) evening(ctx context.Context, now time.Time, at string) {
	day := now.Format("2006-01-02")
	t, ok := clockOn(now, at)
	if !ok || now.Before(t) || n.sent(ctx, "evening:"+day) {
		return
	}
	var e struct {
		Logged bool `json:"logged"`
	}
	if !n.get(ctx, "/v1/evenings/"+day, nil, &e) {
		return
	}
	if e.Logged {
		n.mark(ctx, "evening:"+day)
		return
	}
	n.send(ctx, "evening:"+day, push.Message{Title: "Log this evening",
		Body: "Caffeine late, alcohol, a late meal, screens in bed? One tap each, on Today.", Path: "/", Tag: "evening", TTL: 3 * 3600})
}

// checkIn asks how a ride went, a few minutes after it lands and within
// hours of its end. A strength session is checked in as it ends, in the app.
func (n *Nudger) checkIn(ctx context.Context, now time.Time) {
	var p struct {
		Activity struct {
			ID       string `json:"id"`
			Sport    string `json:"sport"`
			Name     string `json:"name"`
			StartAt  int64  `json:"start_at"`
			ElapsedS int    `json:"elapsed_s"`
		} `json:"activity"`
	}
	if !n.get(ctx, "/v1/checkin/pending", nil, &p) || p.Activity.ID == "" || p.Activity.Sport == "strength" {
		return
	}
	end := time.UnixMilli(p.Activity.StartAt).Add(time.Duration(p.Activity.ElapsedS) * time.Second)
	key := "checkin:" + p.Activity.ID
	if now.Sub(end) < checkInAfter || n.sent(ctx, key) {
		return
	}
	if now.Sub(end) > checkInWithin {
		n.mark(ctx, key)
		return
	}
	n.send(ctx, key, push.Message{Title: "How did it go?", Body: p.Activity.Name, Path: "/activity/" + p.Activity.ID, Tag: "checkin", TTL: 6 * 3600})
}

// ---- Plumbing --------------------------------------------------------------------------

const sentKey = "push:"

func (n *Nudger) sent(ctx context.Context, key string) bool {
	_, err := n.Store.SyncState(ctx, sentKey+key)
	return err == nil
}

func (n *Nudger) mark(ctx context.Context, key string) {
	if err := n.Store.SetSyncState(ctx, sentKey+key, time.Now().UTC().Format(time.RFC3339)); err != nil {
		n.Log.Warn("nudge: mark sent", "key", key, "err", err.Error())
	}
}

// send sends m and marks key sent. A send that may work later is tried again
// next minute; one Outpost refuses outright is marked, so it isn't retried
// every minute.
func (n *Nudger) send(ctx context.Context, key string, m push.Message) {
	n.mu.Lock()
	if n.to != "" {
		m.To = []string{n.to}
	}
	n.mu.Unlock()
	devices, err := n.Push.Send(ctx, m)
	if err != nil {
		n.Log.Warn("nudge: send", "kind", m.Tag, "err", err.Error())
		if !errors.Is(err, push.ErrLater) {
			n.mark(ctx, key)
		}
		return
	}
	n.mark(ctx, key)
	n.Log.Info("nudge sent", "kind", m.Tag, "devices", devices)
}

// slowDue reports whether a slow check may be asked now, and if so notes
// that it was.
func (n *Nudger) slowDue(kind string, now time.Time) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.asked == nil {
		n.asked = map[string]time.Time{}
	}
	if last, ok := n.asked[kind]; ok && now.Sub(last) < slowEvery && !now.Before(last) {
		return false
	}
	n.asked[kind] = now
	return true
}

// slowAgain lets a slow check be asked again next minute.
func (n *Nudger) slowAgain(kind string) {
	n.mu.Lock()
	delete(n.asked, kind)
	n.mu.Unlock()
}

// get reads one of the app's own endpoints into v. A 204 or an error is
// false: nothing to go on.
func (n *Nudger) get(ctx context.Context, path string, q url.Values, v any) bool {
	u := path
	if len(q) > 0 {
		u += "?" + q.Encode()
	}
	req := httptest.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	rec := httptest.NewRecorder()
	n.API.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		if rec.Code != http.StatusNoContent {
			n.Log.Warn("nudge: read", "path", path, "status", rec.Code)
		}
		return false
	}
	return json.Unmarshal(rec.Body.Bytes(), v) == nil
}

// clockOn is "HH:MM" on day's date, in day's zone. When day is in the
// afternoon or evening, a time before noon is after midnight, the next day.
func clockOn(day time.Time, hm string) (time.Time, bool) {
	h, m, ok := strings.Cut(hm, ":")
	if !ok {
		return time.Time{}, false
	}
	c, err := time.Parse("15:04", h+":"+m)
	if err != nil {
		return time.Time{}, false
	}
	t := time.Date(day.Year(), day.Month(), day.Day(), c.Hour(), c.Minute(), 0, 0, day.Location())
	if c.Hour() < 12 && day.Hour() >= 12 {
		t = t.AddDate(0, 0, 1)
	}
	return t, true
}
