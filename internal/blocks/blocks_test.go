package blocks

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/sroberts/outpost/pkg/bustest"

	"domestique/internal/bus"
	"domestique/internal/store"
)

var quiet = slog.New(slog.NewTextHandler(io.Discard, nil))

func eventually(t *testing.T, what string, cond func() bool) {
	t.Helper()
	for end := time.Now().Add(5 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		if cond() {
			return
		}
	}
	t.Fatalf("timed out waiting for %s", what)
}

func TestBus(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	loc, _ := time.LoadLocation("America/New_York")
	b := bustest.Start(t,
		bustest.App{Name: "domestique", Publishes: store.EventNames, Subscribes: []string{Moved}},
		bustest.App{Name: "span", Publishes: []string{"block.moved"}, Subscribes: []string{"outpost.domestique.card.>"}})
	env := b.Env("domestique")
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = st.Close() }) // test teardown

	bs := bus.New(env["OUTPOST_BUS_URL"], env["OUTPOST_BUS_CREDS"], "domestique", st, quiet)
	bs.Flush = func(ctx context.Context) error { return st.FlushCards(ctx, loc) }
	f := &Follower{Store: st, Loc: loc, App: "domestique", Log: quiet}
	done := bs.Subscribe(ctx, Moved, f.Handle)
	go bs.Publish(ctx, 50*time.Millisecond)
	t.Cleanup(func() { cancel(); <-done; bs.Close() })

	day := time.Now().In(loc).AddDate(0, 0, 3).Format(time.DateOnly)
	later := time.Now().In(loc).AddDate(0, 0, 5)
	ride, err := st.PutRidePlan(ctx, store.RidePlan{Date: day, Name: "Endurance, rolling", Kind: "outdoor", DurationMin: 120})
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SetBusIdentity(ctx, "scott", "https://domestique.example.ts.net"); err != nil {
		t.Fatal(err)
	}

	latest := func() (store.Card, bool) {
		evs, err := b.Events(ctx, "outpost.domestique.card.changed", 10)
		if err != nil || len(evs) == 0 {
			return store.Card{}, false
		}
		e := evs[0].Event // newest first
		if e.OutpostUser != "scott" || e.Type != "outpost.domestique.card.changed.v1" || e.Subject != ride.ID {
			t.Fatalf("envelope: %+v", e)
		}
		var c store.Card
		return c, json.Unmarshal(e.Data, &c) == nil
	}
	eventually(t, "the card", func() bool { c, ok := latest(); return ok && c.Date == day && c.Kind == "ride" })

	// Span's block for the ride moved to a later evening: the ride follows.
	at := time.Date(later.Year(), later.Month(), later.Day(), 18, 0, 0, 0, loc)
	if _, err := b.PublishEvent(ctx, Moved, "scott", "ev", map[string]any{
		"event_id": "e1", "source": map[string]string{"app": "domestique", "id": ride.ID},
		"all_day": false, "start": at.UTC().Format(time.RFC3339), "end": at.Add(2 * time.Hour).UTC().Format(time.RFC3339),
	}); err != nil {
		t.Fatal(err)
	}
	to := at.Format(time.DateOnly)
	eventually(t, "the ride moved", func() bool { p, err := st.RidePlanByID(ctx, ride.ID); return err == nil && p.Date == to })
	eventually(t, "the moved card", func() bool { c, ok := latest(); return ok && c.Date == to && c.ID == ride.ID })
	if dl, _ := b.DLQ(ctx, "domestique", 10); len(dl) != 0 {
		t.Fatalf("dead letters: %+v", dl)
	}
}

func TestFollowerIgnores(t *testing.T) {
	ctx := context.Background()
	loc, _ := time.LoadLocation("America/New_York")
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	now := time.Date(2026, 12, 5, 12, 0, 0, 0, loc)
	f := &Follower{Store: st, Loc: loc, App: "domestique", Log: quiet, Now: func() time.Time { return now }}
	if err := st.SetBusIdentity(ctx, "scott", ""); err != nil {
		t.Fatal(err)
	}
	ride, _ := st.PutRidePlan(ctx, store.RidePlan{Date: "2026-12-08", Name: "Ride", Kind: "indoor", DurationMin: 60})
	_, _ = st.PutRidePlan(ctx, store.RidePlan{Date: "2026-12-10", Name: "Other", Kind: "indoor", DurationMin: 60})
	past, _ := st.PutRidePlan(ctx, store.RidePlan{Date: "2026-12-01", Name: "Past", Kind: "indoor", DurationMin: 60})

	ev := func(user, app, id, start string, allDay bool, rrule string) bus.Event {
		d, _ := json.Marshal(map[string]any{"source": map[string]string{"app": app, "id": id}, "all_day": allDay, "start": start, "rrule": rrule})
		return bus.Event{ID: "x", App: "span", Type: Moved + ".v1", OutpostUser: user, Data: d}
	}
	for name, e := range map[string]bus.Event{
		"another user":      ev("mallory", "domestique", ride.ID, "2026-12-09", true, ""),
		"another app":       ev("scott", "tasking", ride.ID, "2026-12-09", true, ""),
		"a series":          ev("scott", "domestique", ride.ID, "2026-12-09", true, "FREQ=WEEKLY"),
		"into the past":     ev("scott", "domestique", ride.ID, "2026-12-04", true, ""),
		"onto a taken day":  ev("scott", "domestique", ride.ID, "2026-12-10", true, ""),
		"a past plan":       ev("scott", "domestique", past.ID, "2026-12-09", true, ""),
		"an unknown plan":   ev("scott", "domestique", "ride-nope", "2026-12-09", true, ""),
		"a bad start":       ev("scott", "domestique", ride.ID, "soon", false, ""),
		"another version":   {ID: "x", App: "span", Type: Moved + ".v2", OutpostUser: "scott"},
		"not json":          {ID: "x", App: "span", Type: Moved + ".v1", OutpostUser: "scott", Data: json.RawMessage(`[`)},
		"from someone else": {ID: "x", App: "intruder", Type: Moved + ".v1", OutpostUser: "scott"},
	} {
		if err := f.Handle(ctx, e); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	for _, p := range []store.RidePlan{ride, past} {
		if got, _ := st.RidePlanByID(ctx, p.ID); got.Date != p.Date {
			t.Errorf("%s moved to %s", p.Name, got.Date)
		}
	}
	// A timed block late in the evening counts for the athlete's own day.
	if err := f.Handle(ctx, ev("scott", "domestique", ride.ID, "2026-12-09T03:30:00Z", false, "")); err != nil {
		t.Fatal(err)
	}
	if got, _ := st.RidePlanByID(ctx, ride.ID); got.Date != "2026-12-08" {
		t.Errorf("22:30 on the 8th in New York moved it to %s", got.Date)
	}
}

func TestRecorderOrigin(t *testing.T) {
	rc := &Recorder{Log: quiet, Store: func() *store.Store { return nil }}
	for _, tc := range []struct{ proto, host, want string }{
		{"https", "domestique.tail.ts.net", "https://domestique.tail.ts.net"},
		{"", "domestique.tail.ts.net", ""},
		{"https", "evil.example/x", ""},
		{"https", "u@evil.example", ""},
	} {
		r := httptest.NewRequest("GET", "/", nil)
		r.Header.Set("X-Forwarded-Host", tc.host)
		if tc.proto != "" {
			r.Header.Set("X-Forwarded-Proto", tc.proto)
		}
		if got := rc.originOf(r); got != tc.want {
			t.Errorf("%+v: %q", tc, got)
		}
	}
	rc.Fixed = "https://fixed.example/"
	if got := rc.originOf(httptest.NewRequest("GET", "/", nil)); got != "https://fixed.example" {
		t.Errorf("fixed: %q", got)
	}
	// Unverified callers aren't recorded (and nothing breaks without a store).
	served := false
	rc.Wrap(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { served = true })).ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", "/", nil))
	if !served {
		t.Fatal("not passed on")
	}
}
