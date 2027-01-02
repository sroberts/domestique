package api

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"domestique/internal/store"
	"domestique/internal/zwift"
)

func TestZwiftRoutes(t *testing.T) {
	_, st, h := testAPI(t)
	get := func(q string) zwiftRoutesResp {
		t.Helper()
		w := call(t, h, "GET", "/v1/zwift/routes"+q, "")
		if w.Code != 200 {
			t.Fatalf("%s: %d %s", q, w.Code, w.Body)
		}
		var r zwiftRoutesResp
		_ = json.Unmarshal(w.Body.Bytes(), &r)
		return r
	}
	if r := get(""); len(r.Routes) != len(zwift.Routes()) || r.PaceRides != 0 {
		t.Fatalf("%d routes, pace from %d rides", len(r.Routes), r.PaceRides)
	}
	r := get("?q=WATOPIA+road+sky")
	if len(r.Routes) != 1 || r.Routes[0].Slug != "road-to-sky" {
		t.Fatalf("search: %+v", r.Routes)
	}
	before := r.Routes[0].LapMin
	for _, x := range get("?min_km=20&max_km=30&max_climb_m=200").Routes {
		if g := x.Ride(1); g.DistanceKm < 20 || g.DistanceKm > 30 || g.ClimbM > 200 {
			t.Errorf("%s is outside the filter: %+v", x.Slug, g)
		}
	}
	if r := get("?limit=5"); len(r.Routes) != 5 || r.Total != len(zwift.Routes()) {
		t.Fatalf("limit: %d of %d", len(r.Routes), r.Total)
	}
	for _, bad := range []string{"?min_km=far", "?max_km=-1", "?limit=NaN"} {
		if w := call(t, h, "GET", "/v1/zwift/routes"+bad, ""); w.Code != 400 {
			t.Errorf("%s: %d, want 400", bad, w.Code)
		}
	}

	// Rides with no altitude can't say how hilly they were.
	for i := range 3 {
		if err := st.PutActivity(context.Background(), store.Activity{ID: fmt.Sprint("blind", i), Sport: "virtual_ride",
			StartAt: time.Now().AddDate(0, 0, -i-1).UnixMilli(), ElapsedS: 3600, MovingS: 3600, DistanceM: 12000, Metrics: json.RawMessage(`{}`)}); err != nil {
			t.Fatal(err)
		}
	}
	if r := get("?limit=1"); r.PaceRides != 0 {
		t.Fatalf("pace from %d rides with no altitude", r.PaceRides)
	}

	// Three flat hours at 20 km/h: slower than assumed, so routes take longer.
	for i := range 3 {
		if err := st.PutActivity(context.Background(), store.Activity{ID: fmt.Sprint("r", i), Sport: "virtual_ride",
			StartAt: time.Now().AddDate(0, 0, -i-1).UnixMilli(), ElapsedS: 3600, MovingS: 3600, DistanceM: 20000, Metrics: json.RawMessage(`{"ascent_m":1}`)}); err != nil {
			t.Fatal(err)
		}
	}
	r = get("?q=road+to+sky")
	if got := r.Routes[0].LapMin; r.PaceRides != 3 || got < before*1.49 || got > before*1.51 {
		t.Fatalf("lap %v min from %d rides, want half as long again as %v", got, r.PaceRides, before)
	}
}

func TestRidePlanOnAZwiftRoute(t *testing.T) {
	_, _, h := testAPI(t)
	put := func(body string) (store.RidePlan, int, string) {
		w := call(t, h, "PUT", "/v1/ride-plans/2026-11-20", body)
		var p store.RidePlan
		_ = json.Unmarshal(w.Body.Bytes(), &p)
		return p, w.Code, w.Body.String()
	}
	// The route alone is enough.
	p, code, body := put(`{"route":"jungle-circuit","laps":3}`)
	if code != 200 || p.Name != "Jungle Circuit in Watopia" || p.Kind != "indoor" || p.DurationMin < 30 || p.Laps != 3 ||
		p.RouteInfo == nil || p.RouteInfo.DistanceKm < 23 || p.RouteInfo.ClimbM < 249 {
		t.Fatalf("%d %s", code, body)
	}
	if f := rideFact(p); !strings.Contains(f, "m of climbing") {
		t.Errorf("fact %q", f)
	}
	// What the athlete says wins.
	if p, _, body = put(`{"route":"jungle-circuit","name":"Tempo laps","duration_min":50}`); p.Name != "Tempo laps" || p.DurationMin != 50 || p.Laps != 1 {
		t.Fatal(body)
	}
	// Moving the ride keeps its route.
	var moved store.RidePlan
	_ = json.Unmarshal(call(t, h, "POST", "/v1/ride-plans/2026-11-20/move", `{"to":"2026-11-21"}`).Body.Bytes(), &moved)
	if moved.Route != "jungle-circuit" || moved.RouteInfo == nil {
		t.Fatalf("moved %+v", moved)
	}
	// Replanned without one, the route goes.
	if p, _, body = put(`{"name":"Spin","kind":"indoor","duration_min":30,"laps":4}`); p.Route != "" || p.Laps != 0 || p.RouteInfo != nil {
		t.Fatal(body)
	}
	for _, c := range []struct{ body, want string }{
		{`{"route":"nowhere"}`, "route"},
		{`{"route":"jungle-circuit","kind":"outdoor"}`, "indoor"},
		{`{"route":"jungle-circuit","laps":21}`, "laps"},
		{`{"route":"jungle-circuit","laps":-1}`, "laps"},
		{`{"route":"road-to-sky","laps":2}`, "loop"},
	} {
		if _, code, body := put(c.body); code != 400 || !strings.Contains(body, c.want) {
			t.Errorf("%s: %d %s, want 400 about %s", c.body, code, body, c.want)
		}
	}
}

func TestARouteRiddenFastCounts(t *testing.T) {
	p := store.RidePlan{DurationMin: 60, RouteInfo: &zwift.Ride{DistanceKm: 20}}
	fast := store.Activity{Sport: "virtual_ride", MovingS: 40 * 60, DistanceM: 20100}
	if !covers(p, fast) {
		t.Error("the whole route in 40 of 60 min should count")
	}
	if fast.DistanceM = 9000; covers(p, fast) {
		t.Error("under half the route in 40 of 60 min shouldn't count")
	}
	fast.DistanceM, fast.Sport = 20100, "ride"
	if covers(p, fast) {
		t.Error("an outdoor ride doesn't ride a Zwift route")
	}
	fast.Sport, fast.MovingS = "virtual_ride", 25*60
	if covers(p, fast) {
		t.Error("25 of 60 min is too short, whatever the distance")
	}
	p.RouteInfo, fast.MovingS = nil, 40*60
	if covers(p, fast) {
		t.Error("with no route, distance says nothing")
	}
}
