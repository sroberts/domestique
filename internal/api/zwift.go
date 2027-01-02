package api

import (
	"context"
	"encoding/json"
	"math"
	"net/http"
	"slices"
	"strconv"
	"time"

	"domestique/internal/activity"
	"domestique/internal/store"
	"domestique/internal/zwift"
)

// Zwift routes a ride can be planned on, with how long each would take.

const (
	// defaultEffortKmh is the speed over effort kilometres (zwift.EffortKm)
	// assumed until there are paceRides indoor rides to read it from.
	defaultEffortKmh = 30.0
	paceRides        = 3
	paceWeeks        = 12
)

// zwiftRoute is a route with the minutes it takes this athlete, about: the
// lead-in once, then each lap.
type zwiftRoute struct {
	zwift.Route
	LeadInMin float64 `json:"lead_in_min"`
	LapMin    float64 `json:"lap_min"`
}

type zwiftRoutesResp struct {
	Routes []zwiftRoute `json:"routes"`
	Total  int          `json:"total"` // how many matched, before limit
	// PaceRides is how many of the athlete's rides the minutes come from; 0
	// when there are too few and a usual speed stands in.
	PaceRides int `json:"pace_rides"`
}

func (a *API) registerZwift(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/zwift/routes", a.zwiftRoutes)
}

// zwiftRoutes lists routes by name: ?q= words in the name or world,
// ?min_km=, ?max_km=, ?min_climb_m= and ?max_climb_m= on one lap with its
// lead-in, and ?limit=.
func (a *API) zwiftRoutes(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	bound := map[string]float64{"min_km": 0, "max_km": math.Inf(1), "min_climb_m": 0, "max_climb_m": math.Inf(1), "limit": math.Inf(1)}
	for k := range bound {
		s := q.Get(k)
		if s == "" {
			continue
		}
		v, err := strconv.ParseFloat(s, 64)
		if err != nil || !(v >= 0) {
			writeErr(w, http.StatusBadRequest, k+" must be a number, 0 or more")
			return
		}
		bound[k] = v
	}
	kmh, n, err := a.effortPace(r.Context())
	if err != nil {
		a.fail(w, r, err)
		return
	}
	resp := zwiftRoutesResp{Routes: []zwiftRoute{}, PaceRides: n}
	for _, x := range zwift.Routes() {
		one := x.Ride(1)
		if climb := float64(one.ClimbM); !x.Matches(q.Get("q")) || one.DistanceKm < bound["min_km"] || one.DistanceKm > bound["max_km"] ||
			climb < bound["min_climb_m"] || climb > bound["max_climb_m"] {
			continue
		}
		resp.Total++
		if float64(len(resp.Routes)) < bound["limit"] {
			resp.Routes = append(resp.Routes, timed(x, kmh))
		}
	}
	writeJSON(w, http.StatusOK, resp)
}

func timed(x zwift.Route, kmh float64) zwiftRoute {
	min := func(km, climb float64) float64 { return math.Round(zwift.EffortKm(km, climb)/kmh*600) / 10 }
	return zwiftRoute{Route: x, LeadInMin: min(x.LeadInKm, x.LeadInClimbM), LapMin: min(x.LapKm, x.LapClimbM)}
}

// effortPace is the athlete's usual indoor speed in effort kilometres an
// hour, the median of the last 12 weeks' rides, and how many rides that is.
// Reading it from their own rides takes in their power and weight.
func (a *API) effortPace(ctx context.Context) (kmh float64, rides int, err error) {
	acts, err := a.Store.ListActivities(ctx, store.ActivityQuery{
		From: time.Now().AddDate(0, 0, -7*paceWeeks).UnixMilli(), Sports: []string{activity.SportVirtualRide}})
	if err != nil {
		return 0, 0, err
	}
	var speeds []float64
	for _, x := range acts {
		mins := rideMinutes(x)
		if mins < 15 || x.DistanceM < 5000 {
			continue
		}
		var m activity.Metrics
		_ = json.Unmarshal(x.Metrics, &m)
		if m.AscentM <= 0 {
			continue // no altitude recorded, so a hilly ride would read as a slow flat one
		}
		v := zwift.EffortKm(x.DistanceM/1000, float64(m.AscentM)) / (float64(mins) / 60)
		if v >= 10 && v <= 70 { // a trainer's odd distance says nothing
			speeds = append(speeds, v)
		}
	}
	if len(speeds) < paceRides {
		return defaultEffortKmh, 0, nil
	}
	slices.Sort(speeds)
	k := len(speeds)
	return (speeds[(k-1)/2] + speeds[k/2]) / 2, k, nil
}

// fillRoute checks a plan's Zwift route and fills in what the route can say
// for itself: a name, indoors, one lap, and about how long it takes. It
// returns what's wrong with the plan, if anything.
func (a *API) fillRoute(ctx context.Context, p *store.RidePlan) (string, error) {
	if p.Route == "" {
		p.Laps = 0
		return "", nil
	}
	x, ok := zwift.Find(p.Route)
	if !ok {
		return "route must be the slug of a Zwift route (GET /v1/zwift/routes)", nil
	}
	if p.Laps == 0 {
		p.Laps = 1
	}
	if p.Kind == "" {
		p.Kind = "indoor"
	}
	if p.Name == "" {
		p.Name = x.Title()
	}
	switch {
	case p.Kind != "indoor":
		return "a ride on a Zwift route must be indoor", nil
	case p.Laps < 1 || p.Laps > zwift.MaxLaps:
		return "laps must be 1-" + strconv.Itoa(zwift.MaxLaps), nil
	case p.Laps > 1 && !x.Loop:
		return x.Name + " isn't a loop, so laps must be 1", nil
	}
	if p.DurationMin == 0 {
		kmh, _, err := a.effortPace(ctx)
		if err != nil {
			return "", err
		}
		t := timed(x, kmh)
		p.DurationMin = max(10, int(math.Round(t.LeadInMin+float64(p.Laps)*t.LapMin)))
	}
	return "", nil
}
