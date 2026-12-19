package nudge

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"sync"
	"testing"
	"time"

	"domestique/internal/push"
	"domestique/internal/store"
)

// fakeAPI answers the endpoints the nudges read with whatever the test sets.
type fakeAPI struct {
	mu      sync.Mutex
	answers map[string]any // path -> JSON body; nil body is 204
	asked   []string       // path?query, in order
}

func (f *fakeAPI) set(path string, v any) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.answers[path] = v
}

func (f *fakeAPI) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.asked = append(f.asked, r.URL.RequestURI())
	v, ok := f.answers[r.URL.Path]
	if !ok {
		http.NotFound(w, r)
		return
	}
	if v == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	_ = json.NewEncoder(w).Encode(v)
}

type fakePush struct {
	sent []push.Message
	err  error
}

func (p *fakePush) Send(_ context.Context, m push.Message) (int, error) {
	if p.err != nil {
		return 0, p.err
	}
	p.sent = append(p.sent, m)
	return 1, nil
}

var loc = time.FixedZone("test", -5*3600)

func at(day, hm string) time.Time {
	t, err := time.ParseInLocation("2006-01-02 15:04", day+" "+hm, loc)
	if err != nil {
		panic(err)
	}
	return t
}

func setup(t *testing.T, s Settings) (*Nudger, *fakeAPI, *fakePush) {
	t.Helper()
	st, err := store.Open(context.Background(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	if err := Save(context.Background(), st, s); err != nil {
		t.Fatal(err)
	}
	api := &fakeAPI{answers: map[string]any{}}
	p := &fakePush{}
	return &Nudger{API: api, Store: st, Push: p, Loc: loc, Log: slog.New(slog.NewTextHandler(io.Discard, nil))}, api, p
}

func TestNothingOnAsksNothing(t *testing.T) {
	n, api, p := setup(t, Settings{})
	n.Tick(context.Background(), at("2026-12-14", "21:30"))
	if len(api.asked) != 0 || len(p.sent) != 0 {
		t.Errorf("asked %v, sent %v", api.asked, p.sent)
	}
}

func today(date, title string, pending bool) map[string]any {
	return map[string]any{"recovery": map[string]any{"date": date, "score": 64},
		"readiness": map[string]any{"title": title, "pending": pending}}
}

func TestCall(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{Call: true})
	day := "2026-12-14"

	api.set("/v1/today", today(day, "Train as planned.", false))
	n.Tick(ctx, at(day, "04:50")) // before the window
	if len(api.asked) != 0 {
		t.Fatalf("asked before 05:00: %v", api.asked)
	}

	// Last night isn't scored yet: Today still shows yesterday's recovery.
	api.set("/v1/today", today("2026-12-13", "Train as planned.", false))
	n.Tick(ctx, at(day, "06:00"))
	// The call is still being written.
	api.set("/v1/today", today(day, "Train as planned.", true))
	n.Tick(ctx, at(day, "06:05")) // within ten minutes: not asked again
	n.Tick(ctx, at(day, "06:11"))
	if len(p.sent) != 0 || len(api.asked) != 2 {
		t.Fatalf("sent %v, asked %v", p.sent, api.asked)
	}

	api.set("/v1/today", today(day, "Train, but hold the weights.", false))
	n.Tick(ctx, at(day, "06:22"))
	if len(p.sent) != 1 || p.sent[0].Title != "Today's call" || p.sent[0].Body != "Train, but hold the weights." || p.sent[0].Path != "/" {
		t.Fatalf("sent %+v", p.sent)
	}
	if api.asked[len(api.asked)-1] != "/v1/today?date="+day {
		t.Errorf("asked %v", api.asked)
	}
	n.Tick(ctx, at(day, "08:00"))
	if len(p.sent) != 1 {
		t.Errorf("sent twice in a day: %+v", p.sent)
	}
}

func TestBedtime(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{Bedtime: true})
	day := "2026-12-14"
	api.set("/v1/bedtime", map[string]any{"bed_by": "22:40", "why": "Hard ride today."})

	n.Tick(ctx, at(day, "15:00"))
	if len(api.asked) != 0 {
		t.Fatalf("asked before 16:00: %v", api.asked)
	}
	n.Tick(ctx, at(day, "16:00"))
	n.Tick(ctx, at(day, "21:59")) // 41 minutes out: looks again, too early
	n.Tick(ctx, at(day, "22:09"))
	if len(p.sent) != 0 {
		t.Fatalf("sent early: %+v", p.sent)
	}
	n.Tick(ctx, at(day, "22:10"))
	if len(p.sent) != 1 || p.sent[0].Title != "Bed by 22:40" || p.sent[0].Body != "Hard ride today." {
		t.Fatalf("sent %+v", p.sent)
	}
	if api.asked[0] != "/v1/bedtime?date="+day {
		t.Errorf("asked %v", api.asked)
	}
	n.Tick(ctx, at(day, "22:30"))
	if len(p.sent) != 1 {
		t.Errorf("sent twice: %+v", p.sent)
	}
}

func TestBedtimeAfterMidnight(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{Bedtime: true})
	api.set("/v1/bedtime", map[string]any{"bed_by": "00:15"})
	n.Tick(ctx, at("2026-12-14", "23:45"))
	if len(p.sent) != 1 || p.sent[0].Title != "Bed by 00:15" {
		t.Fatalf("sent %+v", p.sent)
	}

	// Started after midnight: still the evening before.
	n2, api2, p2 := setup(t, Settings{Bedtime: true})
	api2.set("/v1/bedtime", map[string]any{"bed_by": "00:30"})
	n2.Tick(ctx, at("2026-12-15", "00:05"))
	if len(p2.sent) != 1 || api2.asked[0] != "/v1/bedtime?date=2026-12-14" {
		t.Fatalf("sent %+v, asked %v", p2.sent, api2.asked)
	}
}

func TestBedtimeMissedIsNotSentLate(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{Bedtime: true})
	api.set("/v1/bedtime", map[string]any{"bed_by": "22:00"})
	n.Tick(ctx, at("2026-12-14", "23:30")) // the service was down until now
	n.Tick(ctx, at("2026-12-14", "23:45"))
	if len(p.sent) != 0 {
		t.Errorf("sent a stale bedtime: %+v", p.sent)
	}
}

func TestEvening(t *testing.T) {
	ctx := context.Background()
	day := "2026-12-14"
	n, api, p := setup(t, Settings{Evening: true, EveningAt: "21:30"})
	api.set("/v1/evenings/"+day, map[string]any{"logged": false})
	n.Tick(ctx, at(day, "21:29"))
	if len(api.asked) != 0 {
		t.Fatalf("asked early: %v", api.asked)
	}
	n.Tick(ctx, at(day, "21:30"))
	n.Tick(ctx, at(day, "21:31"))
	if len(p.sent) != 1 || p.sent[0].Tag != "evening" {
		t.Fatalf("sent %+v", p.sent)
	}

	n2, api2, p2 := setup(t, Settings{Evening: true})
	api2.set("/v1/evenings/"+day, map[string]any{"logged": true})
	n2.Tick(ctx, at(day, "21:00"))
	n2.Tick(ctx, at(day, "21:01"))
	if len(p2.sent) != 0 || len(api2.asked) != 1 {
		t.Errorf("logged evening: sent %+v, asked %v", p2.sent, api2.asked)
	}
}

func pending(id, sport string, end time.Time) map[string]any {
	start := end.Add(-90 * time.Minute)
	return map[string]any{"activity": map[string]any{"id": id, "sport": sport, "name": "Morning Ride",
		"start_at": start.UnixMilli(), "elapsed_s": 90 * 60}}
}

func TestCheckIn(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{CheckIn: true})
	end := at("2026-12-14", "09:00")
	api.set("/v1/checkin/pending", pending("a_1", "ride", end))

	n.Tick(ctx, end.Add(2*time.Minute)) // still landing from other sources
	if len(p.sent) != 0 {
		t.Fatalf("sent too soon: %+v", p.sent)
	}
	n.Tick(ctx, end.Add(20*time.Minute))
	n.Tick(ctx, end.Add(21*time.Minute))
	if len(p.sent) != 1 || p.sent[0].Path != "/activity/a_1" || p.sent[0].Body != "Morning Ride" {
		t.Fatalf("sent %+v", p.sent)
	}

	// A strength session is checked in as it ends, in the app.
	api.set("/v1/checkin/pending", pending("a_2", "strength", end))
	n.Tick(ctx, end.Add(30*time.Minute))
	// A ride that ended long ago (Strava history, say) isn't asked about.
	api.set("/v1/checkin/pending", pending("a_3", "ride", end.Add(-8*time.Hour)))
	n.Tick(ctx, end.Add(30*time.Minute))
	// None pending.
	api.set("/v1/checkin/pending", nil)
	n.Tick(ctx, end.Add(31*time.Minute))
	if len(p.sent) != 1 {
		t.Errorf("sent %+v", p.sent)
	}
}

func TestSendFailures(t *testing.T) {
	ctx := context.Background()
	day := "2026-12-14"
	n, api, p := setup(t, Settings{Evening: true})
	api.set("/v1/evenings/"+day, map[string]any{"logged": false})

	p.err = fmt.Errorf("%w: 503", push.ErrLater)
	n.Tick(ctx, at(day, "21:00"))
	p.err = nil
	n.Tick(ctx, at(day, "21:01")) // tried again, and through
	if len(p.sent) != 1 {
		t.Fatalf("not retried after a 503: %+v", p.sent)
	}

	n2, api2, p2 := setup(t, Settings{Evening: true})
	api2.set("/v1/evenings/"+day, map[string]any{"logged": false})
	p2.err = fmt.Errorf("push: 400 bad")
	n2.Tick(ctx, at(day, "21:00"))
	p2.err = nil
	n2.Tick(ctx, at(day, "21:01"))
	if len(p2.sent) != 0 {
		t.Errorf("retried a refused send every minute: %+v", p2.sent)
	}
}

func TestSettings(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if s := Load(ctx, st); s.Any() || s.EveningAt != DefaultEveningAt {
		t.Errorf("fresh settings = %+v", s)
	}
	for _, bad := range []string{"17:59", "24:00", "9:00", "21:60", "21.00"} {
		if err := Save(ctx, st, Settings{Evening: true, EveningAt: bad}); err == nil {
			t.Errorf("saved evening_at %q", bad)
		}
	}
	if err := Save(ctx, st, Settings{Call: true, EveningAt: "22:15"}); err != nil {
		t.Fatal(err)
	}
	if s := Load(ctx, st); !s.Call || s.Evening || s.EveningAt != "22:15" {
		t.Errorf("loaded %+v", s)
	}
}
