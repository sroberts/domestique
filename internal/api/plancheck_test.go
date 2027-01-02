package api

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"domestique/internal/activity"
	"domestique/internal/store"
	"domestique/internal/zwift"
)

func TestRiddenAs(t *testing.T) {
	for _, c := range []struct {
		ifv          float64
		avgHR, maxHR int
		want, by     string
	}{
		{0.55, 0, 190, "recovery", "power"},
		{0.70, 0, 190, "endurance", "power"},
		{0.75, 0, 190, "endurance", "power"}, // a steady long ride at the top of zone 2
		{0.79, 150, 190, "tempo", "power"},   // power wins over heart rate
		{0.86, 0, 190, "threshold", "power"},
		{0, 120, 190, "recovery", "heart_rate"},
		{0, 140, 190, "endurance", "heart_rate"},
		{0, 148, 190, "tempo", "heart_rate"},
		{0, 160, 190, "threshold", "heart_rate"},
		{0, 0, 190, "", ""},
		{0, 150, 0, "", ""},
	} {
		got, by := riddenAs(c.ifv, c.avgHR, c.maxHR)
		if got != c.want || by != c.by {
			t.Errorf("riddenAs(%v, %d, %d) = %q by %q, want %q by %q", c.ifv, c.avgHR, c.maxHR, got, by, c.want, c.by)
		}
	}
}

func TestCheckPlan(t *testing.T) {
	plan := func(intensity string, mins int) store.RidePlan {
		return store.RidePlan{Date: "2026-11-03", Name: "Ride", Kind: "indoor", DurationMin: mins, Intensity: intensity}
	}
	ride := func(mins int, ifv float64) store.Activity {
		a := store.Activity{ID: "r", Sport: "ride", MovingS: mins * 60, ElapsedS: mins*60 + 120, TSS: float64(mins) * ifv * ifv * 100 / 60}
		if ifv > 0 {
			a.LoadMethod, a.Intensity = "power", ifv
		}
		return a
	}
	yes, no := true, false
	for _, c := range []struct {
		name string
		p    store.RidePlan
		a    store.Activity
		hr   int
		want *bool
		as   string
		line string
	}{
		{"as planned", plan("threshold", 60), ride(62, 0.86), 0, &yes, "threshold", "Ridden as planned: 62 min at threshold."},
		{"easier", plan("threshold", 60), ride(60, 0.78), 0, &no, "tempo", "Planned threshold, ridden as tempo."},
		{"harder and short", plan("endurance", 120), ride(70, 0.80), 0, &no, "tempo", "Planned endurance, ridden as tempo, 70 of 120 min."},
		{"cut short", plan("tempo", 90), ride(50, 0.79), 0, &no, "tempo", "Tempo as planned, but cut short: 50 of 90 min."},
		{"vo2 at threshold IF", plan("vo2", 60), ride(60, 0.84), 0, &yes, "vo2", "Ridden as planned: 60 min at VO2 max."},
		{"by heart rate", plan("endurance", 90), ride(95, 0), 140, &yes, "endurance", "Ridden as planned: 95 min at endurance."},
		{"no data", plan("tempo", 60), ride(60, 0), 0, nil, "", "Planned tempo; no power or heart rate to say how hard it was ridden."},
		{"no intensity, long", plan("", 60), ride(55, 0), 0, &yes, "", "Ridden as planned: 55 of 60 min."},
		{"no intensity, short", plan("", 60), ride(30, 0.7), 0, &no, "endurance", "Cut short: 30 of 60 min."},
	} {
		c := c
		t.Run(c.name, func(t *testing.T) {
			got := checkPlan(c.p, c.a, activity.Metrics{AvgHR: c.hr}, 190)
			if (got.AsPlanned == nil) != (c.want == nil) || (c.want != nil && *got.AsPlanned != *c.want) {
				t.Errorf("as planned %v, want %v", got.AsPlanned, c.want)
			}
			if got.RiddenAs != c.as || got.Line != c.line {
				t.Errorf("got %q / %q, want %q / %q", got.RiddenAs, got.Line, c.as, c.line)
			}
		})
	}
}

func TestPlanOver(t *testing.T) {
	today := time.Date(2026, 11, 30, 9, 0, 0, 0, time.UTC)
	day := func(n int) string { return today.AddDate(0, 0, n).Format("2006-01-02") }
	at := func(n, hour int) int64 {
		d := today.AddDate(0, 0, n)
		return time.Date(d.Year(), d.Month(), d.Day(), hour, 0, 0, 0, time.UTC).UnixMilli()
	}
	p := func(n int, intensity string, mins int) store.RidePlan {
		return store.RidePlan{Date: day(n), Intensity: intensity, DurationMin: mins}
	}
	r := func(id string, n, hour, mins int, ifv float64) store.Activity {
		return store.Activity{ID: id, Sport: "ride", StartAt: at(n, hour), MovingS: mins * 60, ElapsedS: mins * 60,
			LoadMethod: "power", Intensity: ifv, Metrics: []byte("{}")}
	}
	plans := []store.RidePlan{
		p(-60, "threshold", 60), // weeks 5-12: as planned
		p(-40, "endurance", 90), // weeks 5-12: missed
		p(-10, "threshold", 60), // ridden as tempo: easier
		p(-5, "endurance", 120), // the longer ride that day is the one, ridden harder
		p(-2, "tempo", 90),      // cut short
		p(-1, "", 60),           // no intensity, long enough
		p(0, "vo2", 60),         // today, not ridden yet: left out
		p(3, "tempo", 60),       // ahead: left out
	}
	rides := []store.Activity{
		r("a", -60, 7, 61, 0.86),
		r("b", -10, 18, 60, 0.77),
		r("commute", -5, 8, 30, 0.6),
		r("c", -5, 10, 125, 0.83),
		r("d", -2, 7, 45, 0.78),
		r("e", -1, 7, 70, 0),
		{ID: "run", Sport: "run", StartAt: at(-40, 7), MovingS: 3600, ElapsedS: 3600, Metrics: []byte("{}")},
	}
	got := planOver(plans, rides, today, time.UTC, 190)
	if want := (planSpan{Planned: 6, Ridden: 5, AsPlanned: 2, Harder: 1, Easier: 1, Short: 1}); got.All != want {
		t.Errorf("12 weeks %+v, want %+v", got.All, want)
	}
	if want := (planSpan{Planned: 4, Ridden: 4, AsPlanned: 1, Harder: 1, Easier: 1, Short: 1}); got.Recent != want {
		t.Errorf("4 weeks %+v, want %+v", got.Recent, want)
	}
	if len(got.Rides) != 6 || got.Rides[1].ActivityID != "" || got.Rides[3].ActivityID != "c" || got.Rides[3].RiddenAs != "threshold" {
		t.Errorf("rides %+v", got.Rides)
	}
}

func TestPlanForPicksTheDaysLongestRide(t *testing.T) {
	a, st, h := testAPI(t)
	ctx := context.Background()
	call(t, h, "PUT", "/v1/ride-plans/2026-11-03", threshold)
	day := time.Date(2026, 11, 3, 0, 0, 0, 0, time.UTC)
	putAct(t, st, "commute", "ride", day.Add(8*time.Hour), 1800, "")
	putAct(t, st, "zwift", "virtual_ride", day.Add(18*time.Hour), 5400, "")
	putAct(t, st, "lift", "strength", day.Add(12*time.Hour), 6000, "")
	putAct(t, st, "other-day", "ride", day.Add(30*time.Hour), 5400, "")
	for id, want := range map[string]bool{"commute": false, "zwift": true, "lift": false, "other-day": false} {
		act, err := st.GetActivity(ctx, id)
		if err != nil {
			t.Fatal(err)
		}
		_, ok, err := a.planFor(ctx, act)
		if err != nil || ok != want {
			t.Errorf("%s: %v %v, want %v", id, ok, err, want)
		}
	}

	// Detail adds the time in the planned zone, power first.
	act, _ := st.GetActivity(ctx, "zwift")
	resp := detailResp{Activity: act, PowerZones: [7]int{60, 600, 900, 1800, 300}, HRZones: [6]int{0, 0, 0, 0, 2000}}
	if err := a.detailPlan(ctx, &resp, 190); err != nil || resp.Planned == nil {
		t.Fatalf("planned %+v, %v", resp.Planned, err)
	}
	if resp.Planned.Zone != 4 || resp.Planned.ZoneSeconds != 1800 || resp.Planned.Plan.Name != "Zwift: Over-unders" {
		t.Errorf("planned %+v, want 1800 s in zone 4", resp.Planned)
	}
	resp = detailResp{Activity: act, HRZones: [6]int{0, 100, 200, 300, 400, 500}}
	if err := a.detailPlan(ctx, &resp, 190); err != nil || resp.Planned.ZoneSeconds != 400 {
		t.Errorf("heart-rate zones: %+v, %v", resp.Planned, err)
	}
}

func TestTrendsAndTodaySayHowThePlanWasRidden(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	now := time.Now().UTC()
	date := now.Format("2006-01-02")
	call(t, h, "PUT", "/v1/ride-plans/"+date, threshold)
	start := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
	if err := st.PutActivity(ctx, store.Activity{ID: "zwift", Sport: "virtual_ride", Name: "Zwift", StartAt: start.UnixMilli(),
		ElapsedS: 5400, MovingS: 5400, TSS: 70, Intensity: 0.76, LoadMethod: "power", Metrics: []byte("{}")}); err != nil {
		t.Fatal(err)
	}
	var tr struct {
		Plans planTrend `json:"plans"`
	}
	w := call(t, h, "GET", "/v1/trends", "")
	if w.Code != 200 {
		t.Fatalf("trends: %d %s", w.Code, w.Body)
	}
	_ = json.Unmarshal(w.Body.Bytes(), &tr)
	if tr.Plans.Recent.Planned != 1 || tr.Plans.Recent.Easier != 1 || len(tr.Plans.Rides) != 1 {
		t.Errorf("plans %+v", tr.Plans)
	}
	var today todayResp
	_ = json.Unmarshal(call(t, h, "GET", "/v1/today?date="+date, "").Body.Bytes(), &today)
	if today.Ride == nil || today.Ride.Check == nil || today.Ride.Check.Line != "Planned threshold, ridden as tempo." {
		t.Errorf("today's ride %+v", today.Ride)
	}
}

func TestAPlannedRouteHasToBeRidden(t *testing.T) {
	sky := &zwift.Ride{DistanceKm: 17.9, ClimbM: 1051}
	jungle := &zwift.Ride{DistanceKm: 29.5, ClimbM: 266}
	flat := &zwift.Ride{DistanceKm: 20, ClimbM: 20}
	yes, no := true, false
	for _, c := range []struct {
		name  string
		route *zwift.Ride
		inten string
		mins  int
		km    float64
		climb int
		ifv   float64
		want  *bool
		off   bool
		line  string
	}{
		{"the route", sky, "threshold", 62, 17.9, 1040, 0.86, &yes, false, "Ridden as planned: 62 min at threshold, 17.9 of 17.9 km, 1,040 of 1,051 m up."},
		{"a flat ride instead", sky, "threshold", 62, 34, 92, 0.86, &no, true, "Threshold as planned, but with far less climbing: 34.0 of 17.9 km, 92 of 1,051 m up."},
		{"a climb instead", flat, "threshold", 62, 20, 900, 0.86, &no, true, "Threshold as planned, but with far more climbing: 20.0 of 20.0 km, 900 of 20 m up."},
		{"unfinished", jungle, "threshold", 60, 18, 160, 0.86, &no, true, "Threshold as planned, but short of the route: 18.0 of 29.5 km, 160 of 266 m up."},
		{"rode on afterwards", jungle, "threshold", 80, 50, 450, 0.86, &yes, false, "Ridden as planned: 80 min at threshold, 50.0 of 29.5 km, 450 of 266 m up."},
		{"flat, a few metres out", flat, "threshold", 60, 20, 48, 0.86, &yes, false, "Ridden as planned: 60 min at threshold, 20.0 of 20.0 km, 48 of 20 m up."},
		{"no altitude", jungle, "threshold", 60, 29, 0, 0.86, &yes, false, "Ridden as planned: 60 min at threshold, 29.0 of 29.5 km."},
		{"nothing recorded but time", jungle, "threshold", 60, 0, 0, 0.86, &yes, false, "Ridden as planned: 60 min at threshold."},
		{"easier and elsewhere", sky, "threshold", 62, 34, 92, 0.70, &no, true, "Planned threshold, ridden as endurance, 34.0 of 17.9 km, 92 of 1,051 m up."},
		{"cut short", jungle, "threshold", 25, 12, 100, 0.86, &no, true, "Threshold as planned, but cut short: 25 of 60 min, 12.0 of 29.5 km, 100 of 266 m up."},
		{"no intensity", sky, "", 60, 34, 92, 0.86, &no, true, "Long enough, but with far less climbing: 34.0 of 17.9 km, 92 of 1,051 m up."},
		{"no power", jungle, "tempo", 60, 29, 250, 0, nil, false, "Planned tempo; no power or heart rate to say how hard it was ridden. 29.0 of 29.5 km, 250 of 266 m up."},
	} {
		t.Run(c.name, func(t *testing.T) {
			p := store.RidePlan{Date: "2026-11-03", DurationMin: 60, Intensity: c.inten, RouteInfo: c.route}
			a := store.Activity{ID: "r", Sport: "virtual_ride", MovingS: c.mins * 60, DistanceM: c.km * 1000, LoadMethod: "power", Intensity: c.ifv}
			got := checkPlan(p, a, activity.Metrics{AscentM: float64(c.climb)}, 190)
			if (got.AsPlanned == nil) != (c.want == nil) || (c.want != nil && *got.AsPlanned != *c.want) {
				t.Errorf("as planned %v, want %v", got.AsPlanned, c.want)
			}
			if got.OffRoute != c.off || got.Line != c.line {
				t.Errorf("off route %v, %q; want %v, %q", got.OffRoute, got.Line, c.off, c.line)
			}
		})
	}
	// The trend counts the right effort on the wrong route by itself.
	day := time.Date(2026, 11, 3, 0, 0, 0, 0, time.UTC)
	ride := store.Activity{ID: "r", Sport: "virtual_ride", StartAt: day.Add(9 * time.Hour).UnixMilli(), MovingS: 3720, ElapsedS: 3720,
		DistanceM: 34000, LoadMethod: "power", Intensity: 0.86, Metrics: json.RawMessage(`{"ascent_m":92}`)}
	plan := store.RidePlan{Date: "2026-11-03", DurationMin: 60, Intensity: "threshold", RouteInfo: sky}
	got := planOver([]store.RidePlan{plan}, []store.Activity{ride}, day.AddDate(0, 0, 1), time.UTC, 190)
	if want := (planSpan{Planned: 1, Ridden: 1, OffRoute: 1}); got.All != want {
		t.Errorf("trend %+v, want %+v", got.All, want)
	}
}
