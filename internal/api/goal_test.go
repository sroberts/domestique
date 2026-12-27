package api

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"domestique/internal/load"
	"domestique/internal/store"
	"domestique/internal/strength"
)

func TestProjectHoldsASteadyLoad(t *testing.T) {
	start := time.Date(2026, 12, 1, 0, 0, 0, 0, time.UTC)
	days := load.Project(50, 50, start, []float64{50, 50, 0})
	if days[0].CTL != 50 || days[0].TSB != 0 || days[1].Date != "2026-12-02" {
		t.Fatalf("steady: %+v", days)
	}
	// A rest day: fatigue falls faster than fitness, so form rises the day after.
	if days[2].ATL >= days[2].CTL || days[2].TSB != 0 {
		t.Fatalf("rest: %+v", days[2])
	}
}

// rode records a ride of tss on each of n days up to and including last.
func rode(t *testing.T, st *store.Store, last time.Time, n int, tss float64) {
	t.Helper()
	for i := range n {
		d := last.AddDate(0, 0, -i).Add(7 * time.Hour)
		if err := st.PutActivity(context.Background(), store.Activity{ID: fmt.Sprintf("r%s", d.Format("0102")), Sport: "ride", Name: "Ride",
			StartAt: d.UnixMilli(), ElapsedS: 3600, MovingS: 3600, TSS: tss, LoadMethod: "power", Intensity: 0.7, Metrics: []byte("{}")}); err != nil {
			t.Fatal(err)
		}
	}
}

func goalAt(t *testing.T, h http.Handler, today string) *goalView {
	t.Helper()
	w := call(t, h, "GET", "/v1/goal?today="+today, "")
	if w.Code != 200 {
		t.Fatalf("goal: %d %s", w.Code, w.Body)
	}
	var got struct {
		Goal *goalView `json:"goal"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	return got.Goal
}

func TestGoalValidates(t *testing.T) {
	_, _, h := testAPI(t)
	for _, c := range []struct{ body, want string }{
		{`{"date":"2026-12-01","name":"Fondo"}`, "today or later"},
		{`{"date":"2028-01-01","name":"Fondo"}`, "within a year"},
		{`{"date":"2026-12-20","name":"  "}`, "name"},
		{`{"date":"2026-12-20","name":"Fondo","form_min":10,"form_max":5}`, "min below max"},
		{`{"date":"20-12-2026","name":"Fondo"}`, "YYYY-MM-DD"},
	} {
		if w := call(t, h, "PUT", "/v1/goal?today=2026-12-02", c.body); w.Code != 400 || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s", c.body, w.Code, w.Body)
		}
	}
	if g := goalAt(t, h, "2026-12-02"); g != nil {
		t.Fatalf("a goal after only bad puts: %+v", g)
	}
	w := call(t, h, "PUT", "/v1/goal?today=2026-12-02", `{"date":"2026-12-20","name":"Fondo"}`)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"form_min":5,"form_max":15`) {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	if w := call(t, h, "DELETE", "/v1/goal", ""); w.Code != 204 {
		t.Fatalf("delete: %d", w.Code)
	}
	if g := goalAt(t, h, "2026-12-02"); g != nil {
		t.Fatalf("goal after delete: %+v", g)
	}
}

func TestGoalProjectsThePlan(t *testing.T) {
	_, st, h := testAPI(t)
	today := time.Date(2026, 12, 2, 0, 0, 0, 0, time.UTC)
	rode(t, st, today.AddDate(0, 0, -1), 60, 60)
	// Hard days through the 10th, then nothing: the last ten days are rest.
	for d := 2; d <= 10; d++ {
		call(t, h, "PUT", fmt.Sprintf("/v1/ride-plans/2026-12-%02d", d), `{"name":"Big day","kind":"outdoor","duration_min":180,"tss":120}`)
	}
	call(t, h, "PUT", "/v1/goal?today=2026-12-02", `{"date":"2026-12-20","name":"Winter Fondo"}`)
	g := goalAt(t, h, "2026-12-02")
	if g == nil || g.DaysOut != 18 || g.Phase != "build" || g.PlannedTo != "2026-12-10" || g.RestDays != 10 || len(g.Days) != 19 {
		t.Fatalf("goal %+v", g)
	}
	if !g.Steep || g.MaxRamp <= steepRamp || g.RampWeek == "" {
		t.Fatalf("ramp %.1f to %s, steep %v", g.MaxRamp, g.RampWeek, g.Steep)
	}
	if g.OnTheDay == nil || g.OnTheDay.Date != "2026-12-20" || g.Form != formAgainst(g.OnTheDay.TSB, g.Goal) {
		t.Fatalf("on the day %+v, form %s", g.OnTheDay, g.Form)
	}
	text := strings.Join(g.Lines, " ")
	for _, want := range []string{"the 10 days after it count as rest", "a steep build", "On the day the plan comes to form"} {
		if !strings.Contains(text, want) {
			t.Errorf("lines %q lack %q", text, want)
		}
	}
	if len(g.Forecasts) != 0 {
		t.Fatalf("recorded a forecast 18 days out: %v", g.Forecasts)
	}

	// Ten days out it records what the plan points to; once past, it scores the day.
	ten := goalAt(t, h, "2026-12-10")
	if f, ok := ten.Forecasts["14"]; !ok || f.DaysOut != 10 || f.TSB != ten.OnTheDay.TSB || ten.Phase != "taper" {
		t.Fatalf("ten days out: phase %s, forecasts %v", ten.Phase, ten.Forecasts)
	}
	past := goalAt(t, h, "2026-12-21")
	if past.Phase != "past" || past.OnTheDay == nil || len(past.Lines) != 2 || !strings.Contains(past.Lines[1], "10 days out the plan pointed to") {
		t.Fatalf("past: %+v", past)
	}
}

func TestGoalCountsTodayAndLifting(t *testing.T) {
	a, st, h := testAPI(t)
	ctx := context.Background()
	today := time.Date(2026, 12, 2, 0, 0, 0, 0, time.UTC)
	for i, tss := range []float64{20, 30, 40} {
		at := today.AddDate(0, 0, -7*(i+1)).Add(18 * time.Hour)
		if err := st.PutActivity(ctx, store.Activity{ID: fmt.Sprintf("lift%d", i), Sport: "strength", Name: "Lift",
			StartAt: at.UnixMilli(), ElapsedS: 3600, MovingS: 3600, TSS: tss, Metrics: []byte("{}")}); err != nil {
			t.Fatal(err)
		}
	}
	call(t, h, "PUT", "/v1/templates/legs", legDay)
	call(t, h, "PUT", "/v1/plans/2026-12-03", `{"template_id":"legs"}`)
	call(t, h, "PUT", "/v1/ride-plans/2026-12-02", `{"name":"Spin","kind":"indoor","duration_min":60,"intensity":"endurance"}`)
	g, _ := a.goalOn(ctx, store.Goal{Date: "2026-12-05", Name: "Crit", FormMin: 5, FormMax: 15}, today)
	if g.LiftTSS != 30 || g.Days[1].TSS != 30 || g.Days[0].TSS != 46.2 {
		t.Fatalf("lift %v, days %+v", g.LiftTSS, g.Days)
	}
	// A 15-minute spin doesn't stand in for the planned hour: the plan still
	// counts, on top of it.
	if err := st.PutActivity(ctx, store.Activity{ID: "spin", Sport: "ride", Name: "Spin", StartAt: today.Add(7 * time.Hour).UnixMilli(),
		ElapsedS: 900, MovingS: 900, TSS: 10, LoadMethod: "power", Intensity: 0.6, Metrics: []byte("{}")}); err != nil {
		t.Fatal(err)
	}
	g, _ = a.goalOn(ctx, store.Goal{Date: "2026-12-05", Name: "Crit", FormMin: 5, FormMax: 15}, today)
	if g.Days[0].TSS != 56.2 {
		t.Fatalf("today after a spin %+v", g.Days[0])
	}
	// Once the planned hour is ridden, its plan doesn't count twice.
	if err := st.PutActivity(ctx, store.Activity{ID: "main", Sport: "ride", Name: "Ride", StartAt: today.Add(17 * time.Hour).UnixMilli(),
		ElapsedS: 3600, MovingS: 3600, TSS: 55, LoadMethod: "power", Intensity: 0.7, Metrics: []byte("{}")}); err != nil {
		t.Fatal(err)
	}
	g, _ = a.goalOn(ctx, store.Goal{Date: "2026-12-05", Name: "Crit", FormMin: 5, FormMax: 15}, today)
	if g.Days[0].TSS != 65 {
		t.Fatalf("today %+v", g.Days[0])
	}
}

func TestGoalCallFramesTheTaper(t *testing.T) {
	push := strength.Readiness{Level: "push", Title: "Fresh and recovered", Detail: "Recovery 80%, form +9. A good day for intensity or a heavier top set."}
	r := push
	goalCall(&r, &goalView{Goal: store.Goal{Name: "Winter Fondo"}, DaysOut: 10, Phase: "taper"})
	if r.Level != "push" || !strings.HasSuffix(r.Detail, "10 days to Winter Fondo: in the taper, keep the intensity and trim the volume.") {
		t.Fatalf("taper: %+v", r)
	}
	r = push
	goalCall(&r, &goalView{Goal: store.Goal{Name: "Winter Fondo"}, DaysOut: 4, Phase: "final_week"})
	if r.Level != "normal" || strings.Contains(r.Detail, "heavier") || !strings.Contains(r.Detail, "4 days to Winter Fondo") {
		t.Fatalf("final week: %+v", r)
	}
	r = push
	goalCall(&r, &goalView{Goal: store.Goal{Name: "Winter Fondo"}, DaysOut: 1, Phase: "final_week"})
	if !strings.Contains(r.Detail, "Winter Fondo is tomorrow") {
		t.Fatalf("tomorrow: %+v", r)
	}
	r = push
	goalCall(&r, &goalView{Goal: store.Goal{Name: "Winter Fondo"}, Phase: "day"})
	if r.Title != "Race day" || !strings.HasPrefix(r.Detail, "Winter Fondo is today.") {
		t.Fatalf("day: %+v", r)
	}
	r = push
	goalCall(&r, &goalView{Goal: store.Goal{Name: "Winter Fondo"}, DaysOut: 30, Phase: "build"})
	if r != push {
		t.Fatalf("build changed the call: %+v", r)
	}
}

func TestTodayCarriesTheGoal(t *testing.T) {
	_, _, h := testAPI(t)
	call(t, h, "PUT", "/v1/goal?today=2026-12-02", `{"date":"2026-12-11","name":"Winter Fondo"}`)
	var r todayResp
	w := call(t, h, "GET", "/v1/today?date=2026-12-02", "")
	_ = json.Unmarshal(w.Body.Bytes(), &r)
	if r.Goal == nil || r.Goal.DaysOut != 9 || r.Goal.Days != nil || !strings.Contains(r.Readiness.Detail, "9 days to Winter Fondo") {
		t.Fatalf("today: goal %+v, call %+v", r.Goal, r.Readiness)
	}
	// Three days after, it has said how the day went and drops off.
	w = call(t, h, "GET", "/v1/today?date=2026-12-15", "")
	r = todayResp{}
	_ = json.Unmarshal(w.Body.Bytes(), &r)
	if r.Goal != nil {
		t.Fatalf("goal four days after: %+v", r.Goal)
	}
}
