package provider

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"testing"
	"time"

	"domestique/internal/store"
)

// A finished cycle and the running one after it, as Whoop's v2 API sends them.
const (
	whoopCycleDone = `{
  "id": 93845, "user_id": 10129,
  "created_at": "2026-12-06T07:02:11.000Z", "updated_at": "2026-12-07T04:31:40.000Z",
  "start": "2026-12-06T03:31:00.000Z", "end": "2026-12-07T04:30:00.000Z",
  "timezone_offset": "-05:00", "score_state": "SCORED",
  "score": {"strain": 11.2, "kilojoule": 9850.4, "average_heart_rate": 68, "max_heart_rate": 171},
  "step_count": 11482
}`
	whoopCycleRunning = `{
  "id": 93846, "user_id": 10129,
  "created_at": "2026-12-07T11:58:00.000Z", "updated_at": "2026-12-07T17:10:00.000Z",
  "start": "2026-12-07T04:30:00.000Z", "end": null,
  "timezone_offset": "-05:00", "score_state": "PENDING_SCORE", "score": null,
  "step_count": 4210
}`
)

func TestStepsOfCycles(t *testing.T) {
	loc, _ := time.LoadLocation("America/New_York")
	var done, running whoopCycle
	if err := json.Unmarshal([]byte(whoopCycleDone), &done); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(whoopCycleRunning), &running); err != nil {
		t.Fatal(err)
	}
	// Asleep at 22:31 on the 5th: the cycle is the 6th.
	p := stepsOf(done, loc)
	if p.ID != "whoop:93845" || p.Date != "2026-12-06" || p.Steps != 11482 || p.EndAt == nil || p.Source != "whoop" {
		t.Fatalf("finished cycle: %+v", p)
	}
	// Asleep at 23:30 on the 6th, still running: the 7th, so far.
	p = stepsOf(running, loc)
	if p.Date != "2026-12-07" || p.Steps != 4210 || p.EndAt != nil || p.UpdatedAt != time.Date(2026, 12, 7, 17, 10, 0, 0, time.UTC).UnixMilli() {
		t.Fatalf("running cycle: %+v", p)
	}
	// Asleep after midnight, at 01:40 on the 7th: still the 7th.
	late := whoopCycle{ID: 1, Start: time.Date(2026, 12, 7, 6, 40, 0, 0, time.UTC)}
	if d := cycleDay(late, loc); d != "2026-12-07" {
		t.Fatalf("after-midnight sleep filed under %s", d)
	}
}

func TestStepsStore(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	loc, _ := time.LoadLocation("America/New_York")
	for _, raw := range []string{whoopCycleDone, whoopCycleRunning} {
		var c whoopCycle
		if err := json.Unmarshal([]byte(raw), &c); err != nil {
			t.Fatal(err)
		}
		if err := st.PutSteps(ctx, stepsOf(c, loc)); err != nil {
			t.Fatal(err)
		}
	}
	// The running cycle's count grows; a later sync overwrites it.
	end := int64(1)
	if err := st.PutSteps(ctx, store.StepPeriod{ID: "whoop:93846", Date: "2026-12-07", StartAt: 0, Steps: 6020, Source: "whoop", UpdatedAt: 1800}); err != nil {
		t.Fatal(err)
	}
	days, err := st.StepsRange(ctx, "2026-12-01", "2026-12-31")
	if err != nil {
		t.Fatal(err)
	}
	if len(days) != 2 || days[0] != (store.DaySteps{Date: "2026-12-06", Steps: 11482, AsOf: time.Date(2026, 12, 7, 4, 31, 40, 0, time.UTC).UnixMilli()}) ||
		days[1] != (store.DaySteps{Date: "2026-12-07", Steps: 6020, Partial: true, AsOf: 1800}) {
		t.Fatalf("days: %+v", days)
	}
	// Two cycles on one day (a short one after an all-nighter) add up.
	if err := st.PutSteps(ctx, store.StepPeriod{ID: "whoop:93844", Date: "2026-12-06", EndAt: &end, Steps: 500, Source: "whoop"}); err != nil {
		t.Fatal(err)
	}
	if d, err := st.GetSteps(ctx, "2026-12-06"); err != nil || d.Steps != 11982 || d.Partial {
		t.Fatalf("summed day: %+v %v", d, err)
	}
	// Reconcile sees only Whoop's cycles that started inside the window.
	since := time.Date(2026, 12, 6, 0, 0, 0, 0, time.UTC).UnixMilli()
	if ids, err := st.StepIDsSince(ctx, "whoop:", since); err != nil || len(ids) != 1 || ids[0] != "whoop:93845" {
		t.Fatalf("ids since: %v %v", ids, err)
	}
	if err := st.DeleteSteps(ctx, "whoop:93846"); err != nil {
		t.Fatal(err)
	}
	if _, err := st.GetSteps(ctx, "2026-12-07"); err != store.ErrNotFound {
		t.Fatalf("deleted day: %v", err)
	}
}

// fakeWhoop answers Whoop API paths with canned bodies and records the paths asked.
type fakeWhoop struct {
	bodies map[string]string
	asked  []string
}

func (f *fakeWhoop) RoundTrip(r *http.Request) (*http.Response, error) {
	path := strings.TrimPrefix(r.URL.Path, "/developer")
	f.asked = append(f.asked, path)
	body, ok := f.bodies[path]
	if !ok {
		body = `{"records":[]}`
	}
	return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(body)),
		Header: http.Header{"Content-Type": {"application/json"}}, Request: r}, nil
}

func syncWhoop(t *testing.T, bodies map[string]string) (*store.Store, *fakeWhoop, error) {
	t.Helper()
	ctx := context.Background()
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	if err := st.PutToken(ctx, store.Token{Provider: "whoop", AccessToken: "test", ExpiresAt: time.Now().Add(time.Hour).UnixMilli()}); err != nil {
		t.Fatal(err)
	}
	f := &fakeWhoop{bodies: bodies}
	c := NewClient(WhoopConfig, FromNone, st, slog.New(slog.NewTextHandler(io.Discard, nil)))
	c.HTTP = &http.Client{Transport: f}
	w := &Whoop{C: c, Loc: time.UTC}
	return st, f, w.Sync(ctx)
}

// A count Whoop can't mean (negative, or past any real day) isn't stored:
// summed into a day, a huge one overflowed and failed GET /v1/recovery.
func TestCycleStepsOutOfRange(t *testing.T) {
	st, _, err := syncWhoop(t, map[string]string{"/v2/cycle": `{"records":[
		{"id": 1, "start": "2026-12-01T04:00:00Z", "end": "2026-12-02T04:00:00Z", "updated_at": "2026-12-02T04:00:00Z", "step_count": 9000000000000000000},
		{"id": 2, "start": "2026-12-01T05:00:00Z", "end": "2026-12-02T05:00:00Z", "updated_at": "2026-12-02T05:00:00Z", "step_count": 9000000000000000000},
		{"id": 3, "start": "2026-12-02T04:00:00Z", "end": "2026-12-03T04:00:00Z", "updated_at": "2026-12-03T04:00:00Z", "step_count": -500},
		{"id": 4, "start": "2026-12-03T04:00:00Z", "end": "2026-12-04T04:00:00Z", "updated_at": "2026-12-04T04:00:00Z", "step_count": 8000},
		{"id": 0, "start": "2026-12-03T05:00:00Z", "updated_at": "2026-12-04T05:00:00Z", "step_count": 100},
		{"id": 5, "updated_at": "2026-12-04T05:00:00Z", "step_count": 100}
	]}`})
	if err != nil {
		t.Fatalf("sync: %v", err)
	}
	days, err := st.StepsRange(context.Background(), "0001-01-01", "9999-12-31")
	if err != nil {
		t.Fatalf("steps range: %v", err)
	}
	if len(days) != 1 || days[0].Date != "2026-12-03" || days[0].Steps != 8000 {
		t.Fatalf("days: %+v", days)
	}
}

// A cycle page that won't decode doesn't hold up sleep and workouts (or
// fail the sync, which would skip the load recalc), and is read again next
// sync.
func TestCycleErrorDoesNotBlockSync(t *testing.T) {
	st, f, err := syncWhoop(t, map[string]string{"/v2/cycle": `{"records":[{"id": 1, "start": "not a time", "step_count": 10}]}`})
	if err != nil {
		t.Fatalf("sync: %v", err)
	}
	if _, err := st.SyncState(context.Background(), "whoop:cycle"); err != store.ErrNotFound {
		t.Fatalf("cycles marked synced after a bad page: %v", err)
	}
	asked := strings.Join(f.asked, " ")
	if !strings.Contains(asked, "/v2/activity/sleep") || !strings.Contains(asked, "/v2/activity/workout") {
		t.Fatalf("sleep and workouts not synced after a bad cycle page: %s", asked)
	}
}
