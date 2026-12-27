package api

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"domestique/internal/store"
	"domestique/internal/strength"
)

// legDay is a template with 7 sets of legs; upper has none.
const (
	legDay = `{"name":"Legs","exercises":[{"name":"Back squat","rest_seconds":180,"sets":[{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100}]},
		{"name":"Romanian deadlift","rest_seconds":120,"sets":[{"reps":8,"weight_kg":80},{"reps":8,"weight_kg":80},{"reps":8,"weight_kg":80}]}]}`
	upperDay = `{"name":"Upper","exercises":[{"name":"Bench press","rest_seconds":120,"sets":[{"reps":5,"weight_kg":70},{"reps":5,"weight_kg":70},{"reps":5,"weight_kg":70},{"reps":5,"weight_kg":70},{"reps":5,"weight_kg":70},{"reps":5,"weight_kg":70}]}]}`
	vo2Ride  = `{"name":"5 x 4 min","kind":"indoor","duration_min":60,"intensity":"vo2"}`
	easyRide = `{"name":"Spin","kind":"indoor","duration_min":60,"intensity":"endurance"}`
)

func TestExerciseGroupsEndpoints(t *testing.T) {
	_, _, h := testAPI(t)
	call(t, h, "PUT", "/v1/templates/legs", legDay)
	call(t, h, "PUT", "/v1/templates/odd", `{"name":"Odd","exercises":[{"name":"Turkish get-up","rest_seconds":60,"sets":[{"reps":3,"weight_kg":16}]}]}`)
	list := func() map[string]exerciseGroup {
		t.Helper()
		var got struct {
			Groups    []map[string]string `json:"groups"`
			Exercises []exerciseGroup     `json:"exercises"`
		}
		_ = json.Unmarshal(call(t, h, "GET", "/v1/exercise-groups", "").Body.Bytes(), &got)
		if len(got.Groups) != 5 || got.Groups[1]["key"] != "posterior" || got.Groups[1]["label"] != "Posterior chain" {
			t.Fatalf("groups %v", got.Groups)
		}
		out := map[string]exerciseGroup{}
		for _, e := range got.Exercises {
			out[e.Name] = e
		}
		return out
	}
	got := list()
	if got["Back squat"].Group != "legs" || got["Back squat"].Chosen || got["Turkish get-up"].Group != "" || len(got) != 3 {
		t.Fatalf("before: %+v", got)
	}
	if w := call(t, h, "PUT", "/v1/exercise-groups/Turkish%20get-up", `{"group":"Core"}`); w.Code != 200 {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	if w := call(t, h, "PUT", "/v1/exercise-groups/Back%20squat", `{"group":""}`); w.Code != 200 || !strings.Contains(w.Body.String(), `"group":""`) {
		t.Fatalf("put none: %d %s", w.Code, w.Body)
	}
	got = list()
	if got["Turkish get-up"].Group != "core" || !got["Turkish get-up"].Chosen || got["Back squat"].Group != "" || !got["Back squat"].Chosen {
		t.Fatalf("after: %+v", got)
	}
	if w := call(t, h, "DELETE", "/v1/exercise-groups/Back%20squat", ""); w.Code != 200 || !strings.Contains(w.Body.String(), `"group":"legs"`) {
		t.Fatalf("delete: %d %s", w.Code, w.Body)
	}
	if got = list(); got["Back squat"].Group != "legs" || got["Back squat"].Chosen {
		t.Fatalf("after delete: %+v", got["Back squat"])
	}
	if w := call(t, h, "PUT", "/v1/exercise-groups/Plank", `{"group":"arms"}`); w.Code != 400 {
		t.Errorf("bad group: %d", w.Code)
	}
}

func TestInterferenceOn(t *testing.T) {
	date := time.Date(2026, 12, 2, 0, 0, 0, 0, time.UTC) // a Wednesday
	key := func(n int) string { return date.AddDate(0, 0, n).Format("2006-01-02") }
	ride := func(intensity string) *store.RidePlan { return &store.RidePlan{Intensity: intensity} }
	lift := &store.Template{}
	type days = map[int]trainingDay
	for _, c := range []struct {
		name     string
		days     days
		text     string // a part of it; "" for none
		kind, to string
	}{
		{"legs yesterday, vo2 today", days{-1: {lifted: true, lowerDone: 8}, 0: {ride: ride("vo2")}}, "A leg day yesterday, 8 sets of legs, and VO2 max planned today", "ride", key(1)},
		{"the next day is taken", days{-1: {lifted: true, lowerDone: 8}, 0: {ride: ride("threshold")}, 1: {ride: ride("endurance")}, 3: {lift: lift, lowerPlanned: 7}}, "threshold planned today", "ride", key(5)},
		{"light legs yesterday", days{-1: {lifted: true, lowerDone: 4}, 0: {ride: ride("vo2")}}, "", "", ""},
		{"a planned leg day not lifted", days{-1: {lift: lift, lowerPlanned: 8}, 0: {ride: ride("vo2")}}, "", "", ""},
		{"today's ride already ridden", days{-1: {lifted: true, lowerDone: 8}, 0: {ride: ride("vo2"), rideDone: true}}, "", "", ""},
		{"an easy ride after legs", days{-1: {lifted: true, lowerDone: 8}, 0: {ride: ride("endurance")}}, "", "", ""},
		{"legs today, vo2 tomorrow", days{0: {lift: lift, lowerPlanned: 7}, 1: {ride: ride("vo2")}}, "A leg day planned today, 7 sets of legs, the day before VO2 max tomorrow", "strength", key(3)},
		{"legs today already lifted", days{0: {lift: lift, lowerPlanned: 7, lifted: true, lowerDone: 7}, 1: {ride: ride("vo2")}}, "", "", ""},
		{"hard ride yesterday, legs today", days{-1: {rideDone: true, hardDone: true}, 0: {lift: lift, lowerPlanned: 7}}, "A hard ride yesterday and a leg day planned today", "strength", key(1)},
		{"same day is left alone", days{0: {lift: lift, lowerPlanned: 7, ride: ride("vo2")}}, "", "", ""},
	} {
		t.Run(c.name, func(t *testing.T) {
			m := map[string]*trainingDay{}
			for n := -1; n <= moveDays+1; n++ {
				d := c.days[n]
				m[key(n)] = &d
			}
			got := interferenceOn(m, date)
			if c.text == "" {
				if got != nil {
					t.Fatalf("got %+v, want none", got)
				}
				return
			}
			if got == nil || !strings.Contains(got.Text, c.text) {
				t.Fatalf("got %+v, want text with %q", got, c.text)
			}
			if got.Move == nil || got.Move.Kind != c.kind || got.Move.From != key(0) || got.Move.To != c.to {
				t.Fatalf("move %+v, want %s to %s", got.Move, c.kind, c.to)
			}
		})
	}
}

// lifted logs a finished session of sets of name on day, each a minute long.
func lifted(t *testing.T, st *store.Store, id string, day time.Time, name string, sets int) {
	t.Helper()
	ctx := context.Background()
	start := day.Add(7 * time.Hour).UnixMilli()
	fin := start + int64(sets)*120_000
	if err := st.PutSession(ctx, store.Session{ID: id, TemplateID: "legs", Name: "Legs", StartedAt: start, FinishedAt: &fin, UpdatedAt: fin}); err != nil {
		t.Fatal(err)
	}
	for i := range sets {
		at := start + int64(i)*120_000
		if err := st.PutSet(ctx, store.Set{ID: id + "-" + string(rune('a'+i)), SessionID: id, ExerciseName: name, SetIndex: i,
			Reps: 5, WeightKg: 100, StartedAt: at, EndedAt: at + 60_000, UpdatedAt: at}); err != nil {
			t.Fatal(err)
		}
	}
}

func TestTodayWarnsOfALegDayBeforeAHardRide(t *testing.T) {
	_, st, h := testAPI(t)
	day := time.Date(2026, 12, 2, 0, 0, 0, 0, time.UTC)
	get := func() todayResp {
		t.Helper()
		var r todayResp
		w := call(t, h, "GET", "/v1/today?date=2026-12-02", "")
		if w.Code != 200 {
			t.Fatalf("today: %d %s", w.Code, w.Body)
		}
		_ = json.Unmarshal(w.Body.Bytes(), &r)
		return r
	}
	call(t, h, "PUT", "/v1/ride-plans/2026-12-02", vo2Ride)
	call(t, h, "PUT", "/v1/ride-plans/2026-12-03", easyRide)
	call(t, h, "PUT", "/v1/templates/legs", legDay)
	call(t, h, "PUT", "/v1/templates/upper", upperDay)
	call(t, h, "PUT", "/v1/plans/2026-12-05", `{"template_id":"legs"}`)
	if r := get(); r.Interference != nil {
		t.Fatalf("interference %+v with no leg day yesterday", r.Interference)
	}
	lifted(t, st, "bench", day.AddDate(0, 0, -1), "Bench press", 8)
	if r := get(); r.Interference != nil {
		t.Fatalf("interference %+v after an upper-body day", r.Interference)
	}
	lifted(t, st, "squat", day.AddDate(0, 0, -1), "Back squat", 7)
	r := get()
	// Thu has a ride, Sat is a leg day, and Fri and Sun are next to it.
	if r.Interference == nil || r.Interference.Move == nil || r.Interference.Move.Kind != "ride" || r.Interference.Move.To != "2026-12-07" {
		t.Fatalf("interference %+v", r.Interference)
	}
	if w := call(t, h, "POST", "/v1/ride-plans/2026-12-02/move", `{"to":"`+r.Interference.Move.To+`"}`); w.Code != 200 {
		t.Fatalf("move: %d %s", w.Code, w.Body)
	}
	if r := get(); r.Interference != nil {
		t.Fatalf("interference %+v after the move", r.Interference)
	}
}

func TestMusclesOver(t *testing.T) {
	loc := time.UTC
	now := time.Date(2026, 12, 2, 12, 0, 0, 0, loc) // Wednesday
	g := strength.Grouper{}
	set := func(sess string, at time.Time, name string) store.Set {
		return store.Set{SessionID: sess, ExerciseName: name, Reps: 5, WeightKg: 50, StartedAt: at.UnixMilli(), EndedAt: at.UnixMilli() + 60_000}
	}
	var sets []store.Set
	legs := func(sess string, at time.Time, n int) {
		for range n {
			sets = append(sets, set(sess, at, "Back squat"))
		}
	}
	legs("old", now.AddDate(0, 0, -7*13), 8)                 // before the 12 weeks
	legs("mon", time.Date(2026, 11, 30, 7, 0, 0, 0, loc), 6) // this week, the day before a key ride
	sets = append(sets, set("mon", time.Date(2026, 11, 30, 7, 30, 0, 0, loc), "Pull-up"))
	legs("last", time.Date(2026, 11, 24, 7, 0, 0, 0, loc), 3) // last week, too few for a leg day
	plans := []store.RidePlan{{Date: "2026-12-01", Intensity: "vo2"}, {Date: "2026-11-25", Intensity: "threshold"},
		{Date: "2026-11-20", Intensity: "threshold"}, {Date: "2026-11-18", Intensity: "endurance"}, {Date: "2026-11-16", Intensity: "vo2"}}
	ride := func(id, date string, ifv float64, method string) store.Activity {
		d, _ := time.ParseInLocation("2006-01-02", date, loc)
		return store.Activity{ID: id, Sport: "ride", StartAt: d.Add(17 * time.Hour).UnixMilli(), ElapsedS: 3600, Intensity: ifv, LoadMethod: method}
	}
	rides := []store.Activity{ride("a", "2026-12-01", 0.80, "power"), ride("b", "2026-11-25", 0.90, "power"),
		ride("c", "2026-11-20", 0.86, "power"), ride("d", "2026-11-18", 0.70, "power"), ride("e", "2026-11-16", 0, "hr")}
	got := musclesOver(g, sets, plans, rides, now, loc)
	if len(got.Weeks) != 12 || got.Weeks[11].Start != "2026-11-30" || got.Weeks[11].Sets["legs"] != 6 || got.Weeks[11].Sets["pull"] != 1 || got.Weeks[10].Sets["legs"] != 3 {
		t.Errorf("weeks %+v / %+v", got.Weeks[10], got.Weeks[11])
	}
	total := 0
	for _, w := range got.Weeks {
		total += w.Sets["legs"]
	}
	if total != 9 {
		t.Errorf("legs over 12 weeks %d, want 9: the old session is out", total)
	}
	a, o := got.Key.AfterLegDay, got.Key.Other
	if a.Rides != 1 || *a.MedianIF != 0.80 || o.Rides != 2 || *o.MedianIF != 0.88 {
		t.Errorf("key rides %+v %v / %+v %v", a, *a.MedianIF, o, *o.MedianIF)
	}
}

// A short spin before the planned ride neither ticks it off nor hides the
// leg-day warning; a ride of 80% of the plan does both.
func TestAShortRideLeavesThePlanOpen(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	day := time.Date(2026, 12, 2, 0, 0, 0, 0, time.UTC)
	get := func() todayResp {
		t.Helper()
		var r todayResp
		_ = json.Unmarshal(call(t, h, "GET", "/v1/today?date=2026-12-02", "").Body.Bytes(), &r)
		return r
	}
	call(t, h, "PUT", "/v1/ride-plans/2026-12-02", vo2Ride) // 60 min
	lifted(t, st, "squat", day.AddDate(0, 0, -1), "Back squat", 7)
	ride := func(id string, at time.Time, mins int) {
		t.Helper()
		if err := st.PutActivity(ctx, store.Activity{ID: id, Sport: "ride", Name: "Ride", StartAt: at.UnixMilli(),
			ElapsedS: mins * 60, MovingS: mins * 60, TSS: float64(mins) / 2, LoadMethod: "power", Intensity: 0.6, Metrics: []byte("{}")}); err != nil {
			t.Fatal(err)
		}
	}
	ride("commute", day.Add(8*time.Hour), 15)
	r := get()
	if r.Ride == nil || r.Ride.Done != nil || r.Ride.Check == nil || !strings.Contains(r.Ride.Check.Line, "15 of 60 min") {
		t.Fatalf("after a 15-minute spin: ride %+v", r.Ride)
	}
	if r.Interference == nil {
		t.Fatal("a 15-minute spin hid the leg-day warning")
	}
	ride("main", day.Add(17*time.Hour), 48)
	r = get()
	if r.Ride == nil || r.Ride.Done == nil || r.Ride.Done.ID != "main" {
		t.Fatalf("after 48 of 60 min: ride %+v", r.Ride)
	}
	if r.Interference != nil {
		t.Fatalf("warning %+v once the ride is in", r.Interference)
	}
}
