package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strconv"
	"strings"
	"time"

	"domestique/internal/activity"
	"domestique/internal/store"
	"domestique/internal/zwift"
)

// A planned ride is ticked off on Today once a ride that day comes in. This
// says whether it was ridden the way it was planned: as long, and as hard.
// How hard comes from the whole ride's intensity factor with power, or its
// average heart rate as a share of max without, bucketed into the plan's
// own intensities. On a planned Zwift route it must also have gone as far and
// climbed about as much as the route does. Threshold and VO2 max can't be told apart from a whole
// ride's numbers, so either counts as the other.

// planCheck is a planned ride set against the ride recorded that day.
type planCheck struct {
	Plan        store.RidePlan `json:"plan"`
	ActivityID  string         `json:"activity_id"`
	DurationMin int            `json:"duration_min"` // moving time
	TSS         int            `json:"tss"`
	IF          float64        `json:"intensity_factor,omitempty"`
	// RiddenAs is the intensity the ride came out at, and By what it was
	// read from ("power" or "heart_rate"); both empty when there was neither.
	RiddenAs string `json:"ridden_as,omitempty"`
	By       string `json:"by,omitempty"`
	// Zone and ZoneSeconds are the planned intensity's zone (1-5, power
	// zones with power, heart-rate zones without) and the time spent in it.
	// Ride Detail only.
	Zone        int `json:"zone,omitempty"`
	ZoneSeconds int `json:"zone_seconds,omitempty"`
	// DistanceKm and ClimbM are what was ridden, on a planned Zwift route,
	// when recorded. OffRoute is set when they don't match the route.
	DistanceKm float64 `json:"distance_km,omitempty"`
	ClimbM     int     `json:"climb_m,omitempty"`
	OffRoute   bool    `json:"off_route,omitempty"`
	// AsPlanned is nil when how hard it was ridden can't be told.
	AsPlanned *bool  `json:"as_planned,omitempty"`
	Line      string `json:"line"`
}

// intensityRank orders the plan's intensities; threshold and vo2 share one.
var intensityRank = map[string]int{"recovery": 0, "endurance": 1, "tempo": 2, "threshold": 3, "vo2": 3}

// planShortShare is how much of the planned time (or, on a planned Zwift
// route, of its distance) a ride must cover to count as ridden as planned.
// A route ridden in less than that time must still take routeTimeShare of it.
const (
	planShortShare = 0.8
	routeTimeShare = 0.5
)

// A ride's climbing matches its route's from climbLow to climbHigh of it, with
// climbSlackM either way: altitude is smoothed when it's recorded, which loses
// metres on rolling roads, and a few metres are nothing on a flat route.
const (
	climbLow    = 0.7
	climbHigh   = 1.5
	climbSlackM = 30
)

// offRoute is how a ride of km with climbM of climbing missed the planned
// route r, or "". Zero is not recorded, and isn't judged. Riding on after the
// route is fine, and may climb on at the same rate.
func offRoute(r zwift.Ride, km float64, climbM int) string {
	climb, want := float64(climbM), float64(r.ClimbM)
	switch {
	case km > 0 && km < planShortShare*r.DistanceKm:
		return "short of the route"
	case climbM <= 0:
		return ""
	case climb < climbLow*want-climbSlackM:
		return "with far less climbing"
	case climb > climbHigh*want*max(1, km/r.DistanceKm)+climbSlackM:
		return "with far more climbing"
	}
	return ""
}

// routeFigures is what was ridden against the route: "34.0 of 29.5 km, 250 of
// 266 m up", leaving out what wasn't recorded.
func routeFigures(r zwift.Ride, km float64, climbM int) string {
	var parts []string
	if km > 0 {
		parts = append(parts, fmt.Sprintf("%.1f of %.1f km", km, r.DistanceKm))
	}
	if climbM > 0 {
		parts = append(parts, metres(climbM)+" of "+metres(r.ClimbM)+" m up")
	}
	return strings.Join(parts, ", ")
}

// metres is n with a comma at the thousands, as the app writes it.
func metres(n int) string {
	if n < 1000 {
		return strconv.Itoa(n)
	}
	return fmt.Sprintf("%d,%03d", n/1000, n%1000)
}

// rideMinutes is how long a ride went, moving time first.
func rideMinutes(act store.Activity) int {
	secs := act.MovingS
	if secs <= 0 {
		secs = act.ElapsedS
	}
	return int(math.Round(float64(secs) / 60))
}

// covers says whether act lasted long enough to count as p ridden: at
// least planShortShare of the planned time. A commute before the planned
// ride doesn't tick it off. On a planned Zwift route an indoor ride's
// distance counts as well, since the planned time is usually an estimate of
// how long the route takes. It still has to last half that time, so a short
// route in a ride planned to go on for an hour doesn't tick it off alone.
func covers(p store.RidePlan, act store.Activity) bool {
	share := planShortShare
	if p.RouteInfo != nil && act.Sport == activity.SportVirtualRide && act.DistanceM >= planShortShare*1000*p.RouteInfo.DistanceKm {
		share = routeTimeShare
	}
	return float64(rideMinutes(act)) >= share*float64(p.DurationMin)
}

// riddenAs buckets a ride into an intensity: by intensity factor when it
// has one (power), or by average heart rate against max. The power edges
// follow the whole-ride factors coach.RideTypes describes: recovery under
// 0.6, endurance to 0.75, tempo to about 0.82 for a session with its
// warm-up and recoveries in.
func riddenAs(ifv float64, avgHR, maxHR int) (intensity, by string) {
	edges := []float64{0.60, 0.76, 0.82} // recovery | endurance | tempo | threshold+
	x := ifv
	by = "power"
	if x <= 0 {
		if avgHR <= 0 || maxHR <= 0 {
			return "", ""
		}
		// Heart rate lags and averages lower over intervals, so its edges
		// sit as shares of max rather than of threshold.
		edges = []float64{0.65, 0.75, 0.80}
		x, by = float64(avgHR)/float64(maxHR), "heart_rate"
	}
	for i, e := range edges {
		if x < e {
			return intensities[i], by
		}
	}
	return "threshold", by
}

// checkPlan sets plan p against the ride act, with metrics m. maxHR is the
// athlete's, for a ride without power.
func checkPlan(p store.RidePlan, act store.Activity, m activity.Metrics, maxHR int) planCheck {
	c := planCheck{Plan: p, ActivityID: act.ID, TSS: int(math.Round(act.TSS))}
	c.DurationMin = rideMinutes(act)
	if act.LoadMethod == "power" && act.Intensity > 0 {
		c.IF = math.Round(act.Intensity*100) / 100
	}
	c.RiddenAs, c.By = riddenAs(c.IF, m.AvgHR, maxHR)
	if c.RiddenAs == "threshold" && p.Intensity == "vo2" {
		c.RiddenAs = "vo2"
	}
	long := covers(p, act)
	var missed, figures string // the route, when one was planned
	if r := p.RouteInfo; r != nil {
		c.DistanceKm, c.ClimbM = math.Round(act.DistanceM/100)/10, int(math.Round(m.AscentM))
		missed, figures = offRoute(*r, c.DistanceKm, c.ClimbM), routeFigures(*r, c.DistanceKm, c.ClimbM)
		c.OffRoute = missed != ""
	}
	tail := "."
	if figures != "" {
		tail = ", " + figures + "."
	}
	of := strconv.Itoa(c.DurationMin) + " of " + strconv.Itoa(p.DurationMin) + " min"
	switch {
	case p.Intensity == "":
		ok := long && !c.OffRoute
		c.AsPlanned = &ok
		switch {
		case ok:
			c.Line = "Ridden as planned: " + of + tail
		case long:
			c.Line = "Long enough, but " + missed + ": " + figures + "."
		default:
			c.Line = "Cut short: " + of + tail
		}
	case c.RiddenAs == "":
		c.Line = "Planned " + intensityWord(p.Intensity) + "; no power or heart rate to say how hard it was ridden."
		if figures != "" {
			c.Line += " " + upperFirst(figures) + "."
		}
	default:
		same := intensityRank[c.RiddenAs] == intensityRank[p.Intensity]
		ok := same && long && !c.OffRoute
		c.AsPlanned = &ok
		switch {
		case ok:
			c.Line = "Ridden as planned: " + strconv.Itoa(c.DurationMin) + " min at " + intensityWord(p.Intensity) + tail
		case same && long:
			c.Line = upperFirst(intensityWord(p.Intensity)) + " as planned, but " + missed + ": " + figures + "."
		case same:
			c.Line = upperFirst(intensityWord(p.Intensity)) + " as planned, but cut short: " + of + tail
		default:
			c.Line = "Planned " + intensityWord(p.Intensity) + ", ridden as " + intensityWord(c.RiddenAs)
			if !long {
				c.Line += ", " + of
			}
			c.Line += tail
		}
	}
	return c
}

func upperFirst(s string) string {
	if s == "" || s == "VO2 max" {
		return s
	}
	return strings.ToUpper(s[:1]) + s[1:]
}

// planZone is the zone (1-5) of a planned intensity.
func planZone(intensity string) int {
	for i, k := range intensities {
		if k == intensity {
			return i + 1
		}
	}
	return 0
}

// planFor is the ride planned on act's day, when act is a ride and the
// longest that day, the one Today ticks the plan off with.
func (a *API) planFor(ctx context.Context, act store.Activity) (store.RidePlan, bool, error) {
	if !activity.IsRide(act.Sport) {
		return store.RidePlan{}, false, nil
	}
	loc := a.loc()
	t := time.UnixMilli(act.StartAt).In(loc)
	p, err := a.Store.GetRidePlan(ctx, t.Format("2006-01-02"))
	if errors.Is(err, store.ErrNotFound) {
		return p, false, nil
	} else if err != nil {
		return p, false, err
	}
	day := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, loc)
	acts, err := a.Store.ListActivities(ctx, store.ActivityQuery{From: day.UnixMilli(), To: day.AddDate(0, 0, 1).UnixMilli() - 1,
		Sports: []string{activity.SportRide, activity.SportVirtualRide}})
	if err != nil {
		return p, false, err
	}
	if best := longest(acts); best == nil || best.ID != act.ID {
		return p, false, nil
	}
	return p, true, nil
}

// longest is the activity with the most elapsed time, or nil.
func longest(acts []store.Activity) *store.Activity {
	var best *store.Activity
	for i := range acts {
		if best == nil || acts[i].ElapsedS > best.ElapsedS {
			best = &acts[i]
		}
	}
	return best
}

// detailPlan fills in Ride Detail's planned ride, with the time spent in
// the planned intensity's zone.
func (a *API) detailPlan(ctx context.Context, resp *detailResp, maxHR int) error {
	p, ok, err := a.planFor(ctx, resp.Activity)
	if err != nil || !ok {
		return err
	}
	c := checkPlan(p, resp.Activity, resp.Metrics, maxHR)
	if z := planZone(p.Intensity); z > 0 {
		switch {
		case resp.PowerZones != [7]int{}:
			c.Zone, c.ZoneSeconds = z, resp.PowerZones[z-1]
		case resp.HRZones != [6]int{}:
			c.Zone, c.ZoneSeconds = z, resp.HRZones[z]
		}
	}
	resp.Planned = &c
	return nil
}

// planSpan counts planned rides over a run of weeks: how many days had one
// whose day has passed, how many were ridden, and how they came out.
type planSpan struct {
	Planned   int `json:"planned"`
	Ridden    int `json:"ridden"`
	AsPlanned int `json:"as_planned"`
	Harder    int `json:"harder"`    // ridden a step harder than planned, or more
	Easier    int `json:"easier"`    // a step easier, or more
	Short     int `json:"short"`     // the right intensity, cut short
	OffRoute  int `json:"off_route"` // the right intensity, but not the planned route's distance or climbing
	Unknown   int `json:"unknown"`   // no power or heart rate to tell
}

// planRide is one planned ride in the trend, in a few words.
type planRide struct {
	Date       string `json:"date"`
	Intensity  string `json:"intensity,omitempty"`
	ActivityID string `json:"activity_id,omitempty"` // "" when it wasn't ridden
	RiddenAs   string `json:"ridden_as,omitempty"`
	AsPlanned  *bool  `json:"as_planned,omitempty"`
}

// planTrend is planned rides over the last 12 weeks against what was
// ridden. A ride planned for today counts once it's ridden.
type planTrend struct {
	Recent planSpan   `json:"last_4_weeks"`
	All    planSpan   `json:"last_12_weeks"`
	Rides  []planRide `json:"rides"`
}

// planOver sets the last 12 weeks' planned rides against rides, every ride
// in that time (or more).
func planOver(plans []store.RidePlan, rides []store.Activity, today time.Time, loc *time.Location, maxHR int) planTrend {
	t := planTrend{Rides: []planRide{}}
	todayS := today.Format("2006-01-02")
	split := today.AddDate(0, 0, -27).Format("2006-01-02")
	byDay := map[string][]store.Activity{}
	for _, x := range rides {
		if activity.IsRide(x.Sport) {
			d := time.UnixMilli(x.StartAt).In(loc).Format("2006-01-02")
			byDay[d] = append(byDay[d], x)
		}
	}
	for _, p := range plans {
		if p.Date > todayS {
			continue
		}
		best := longest(byDay[p.Date])
		if best == nil && p.Date == todayS {
			continue // still to ride
		}
		pr := planRide{Date: p.Date, Intensity: p.Intensity}
		spans := []*planSpan{&t.All}
		if p.Date >= split {
			spans = append(spans, &t.Recent)
		}
		for _, s := range spans {
			s.Planned++
		}
		if best != nil {
			var m activity.Metrics
			_ = json.Unmarshal(best.Metrics, &m)
			c := checkPlan(p, *best, m, maxHR)
			pr.ActivityID, pr.RiddenAs, pr.AsPlanned = best.ID, c.RiddenAs, c.AsPlanned
			for _, s := range spans {
				s.Ridden++
				switch {
				case c.AsPlanned == nil:
					s.Unknown++
				case *c.AsPlanned:
					s.AsPlanned++
				case p.Intensity == "" || intensityRank[c.RiddenAs] == intensityRank[p.Intensity]:
					if c.OffRoute && covers(p, *best) {
						s.OffRoute++
					} else {
						s.Short++
					}
				case intensityRank[c.RiddenAs] > intensityRank[p.Intensity]:
					s.Harder++
				default:
					s.Easier++
				}
			}
		}
		t.Rides = append(t.Rides, pr)
	}
	return t
}
