package api

import (
	"context"
	"errors"
	"math"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"domestique/internal/activity"
	"domestique/internal/store"
	"domestique/internal/strength"
)

// Lifting and riding against each other. Each exercise has a muscle group
// (strength/groups.go); a session with enough sets of legs and posterior
// chain is a leg day. Today says when a leg day falls the day before a
// planned threshold or VO2 max ride, or a hard ride the day before a
// planned leg day, and offers a day to move one of them to. Trends counts
// working sets by group each week, and sets the hard planned rides ridden
// the day after a leg day against the rest.

func (a *API) registerGroups(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/exercise-groups", a.listGroups)
	mux.HandleFunc("PUT /v1/exercise-groups/{name}", a.putGroup)
	mux.HandleFunc("DELETE /v1/exercise-groups/{name}", a.deleteGroup)
}

// grouper is the athlete's aliases and group choices, for grouping lifts.
func (a *API) grouper(ctx context.Context) (strength.Grouper, error) {
	c, err := a.Store.Canon(ctx)
	if err != nil {
		return strength.Grouper{}, err
	}
	set, err := a.Store.ExerciseGroups(ctx)
	return strength.Grouper{Canon: c, Set: set}, err
}

// exerciseGroup is one exercise and its group, with where that came from.
type exerciseGroup struct {
	Name  string `json:"name"`
	Group string `json:"group"` // "" for none
	// Chosen is true when the athlete set it, false when the name
	// suggested it.
	Chosen bool `json:"chosen"`
}

// listGroups lists the group keys and every exercise the athlete uses (by
// the name each counts as), with its group.
func (a *API) listGroups(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	g, err := a.grouper(ctx)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	names, err := a.Store.ExerciseNames(ctx)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	seen := map[string]bool{}
	out := []exerciseGroup{}
	for _, n := range names {
		c := g.Canon.Of(n.Name)
		k := strings.ToLower(c)
		if seen[k] {
			continue
		}
		seen[k] = true
		_, chosen := g.Set[strength.GroupKey(c)]
		out = append(out, exerciseGroup{Name: c, Group: g.Of(c), Chosen: chosen})
	}
	sort.Slice(out, func(i, j int) bool { return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name) })
	writeJSON(w, http.StatusOK, map[string]any{"groups": strength.Groups, "exercises": out})
}

// putGroup sets an exercise's group: {"group": "legs"}, or "" for none.
func (a *API) putGroup(w http.ResponseWriter, r *http.Request) {
	name := strings.Join(strings.Fields(r.PathValue("name")), " ")
	var body struct {
		Group string `json:"group"`
	}
	if name == "" || utf8.RuneCountInString(name) > 80 {
		writeErr(w, http.StatusBadRequest, "name must be 1-80 characters")
		return
	}
	if !readJSON(w, r, &body) {
		return
	}
	g := strings.ToLower(strings.TrimSpace(body.Group))
	if g == "" {
		g = strength.GroupNone
	} else if !strength.ValidGroup(g) {
		writeErr(w, http.StatusBadRequest, "group must be legs, posterior, push, pull, core, or empty for none")
		return
	}
	if err := a.Store.PutExerciseGroup(r.Context(), name, g); err != nil {
		a.fail(w, r, err)
		return
	}
	if g == strength.GroupNone {
		g = ""
	}
	writeJSON(w, http.StatusOK, exerciseGroup{Name: name, Group: g, Chosen: true})
}

// deleteGroup forgets the athlete's choice, so the name's suggestion counts.
func (a *API) deleteGroup(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	name := strings.Join(strings.Fields(r.PathValue("name")), " ")
	if err := a.Store.DeleteExerciseGroup(ctx, name); err != nil {
		a.fail(w, r, err)
		return
	}
	g, err := a.grouper(ctx)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, exerciseGroup{Name: name, Group: g.Of(name)})
}

// ---- Today ------------------------------------------------------------------------

// interference is a leg day and a hard ride too close together, and where
// one of them could go instead.
type interference struct {
	Text string    `json:"text"`
	Move *planMove `json:"move,omitempty"`
}

// planMove is a move to offer: the plan of kind on From, to To.
type planMove struct {
	Kind string `json:"kind"` // ride | strength, as move_planned_workout takes
	From string `json:"from"`
	To   string `json:"to"`
}

// hardIF is the whole-ride intensity factor that makes a ridden ride a hard
// one, the threshold edge planned rides are judged by.
const hardIF = 0.82

// moveDays is how far ahead a move is looked for.
const moveDays = 7

// trainingDay is what a day held or holds, for weighing lifting against
// riding.
type trainingDay struct {
	lowerDone    int  // working sets of legs in sessions lifted that day
	lifted       bool // a session with sets that count
	lift         *store.Template
	lowerPlanned int
	ride         *store.RidePlan
	rideDone     bool
	hardDone     bool // a ride that day at hardIF or more
}

// legDay is a day with a leg day lifted, or planned and not yet lifted.
func (d trainingDay) legDay() bool {
	if d.lifted {
		return d.lowerDone >= strength.HeavyLowerSets
	}
	return d.lowerPlanned >= strength.HeavyLowerSets
}

func (d trainingDay) hardPlanned() bool {
	return d.ride != nil && !d.rideDone && (d.ride.Intensity == "threshold" || d.ride.Intensity == "vo2")
}

// hard is a hard ride ridden that day, or planned and still to ride.
func (d trainingDay) hard() bool { return d.hardDone || d.hardPlanned() }

// trainingDays reads from the day before date to moveDays+1 after.
func (a *API) trainingDays(ctx context.Context, g strength.Grouper, date time.Time) (map[string]*trainingDay, error) {
	loc := a.loc()
	from, to := date.AddDate(0, 0, -1), date.AddDate(0, 0, moveDays+1)
	days := map[string]*trainingDay{}
	for d := from; !d.After(to); d = d.AddDate(0, 0, 1) {
		days[d.Format("2006-01-02")] = &trainingDay{}
	}
	key := func(ms int64) string { return time.UnixMilli(ms).In(loc).Format("2006-01-02") }
	ps, err := a.Store.RidePlansBetween(ctx, from.Format("2006-01-02"), to.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	for i := range ps {
		days[ps[i].Date].ride = &ps[i]
	}
	tpls := map[string]*store.Template{}
	for k, d := range days {
		id, err := a.Store.GetPlan(ctx, k)
		if errors.Is(err, store.ErrNotFound) {
			continue
		} else if err != nil {
			return nil, err
		}
		t, ok := tpls[id]
		if !ok {
			x, err := a.Store.GetTemplate(ctx, id)
			if errors.Is(err, store.ErrNotFound) {
				// The plan's template is gone, but the day is still taken: a
				// move there would be refused.
				d.lift = &store.Template{}
				continue
			} else if err != nil {
				return nil, err
			}
			t = &x
			tpls[id] = t
		}
		d.lift, d.lowerPlanned = t, strength.LowerSets(g.PlannedByGroup(*t))
	}
	// What was done: yesterday and today.
	doneTo := date.AddDate(0, 0, 1).UnixMilli() - 1
	ss, err := a.Store.SessionsBetween(ctx, from.UnixMilli(), doneTo)
	if err != nil {
		return nil, err
	}
	for _, s := range ss {
		sets, err := a.Store.SessionSets(ctx, s.ID)
		if err != nil {
			return nil, err
		}
		if d := days[key(s.StartedAt)]; d != nil && len(strength.Counted(sets)) > 0 {
			d.lifted = true
			d.lowerDone += strength.LowerSets(g.SetsByGroup(sets))
		}
	}
	acts, err := a.Store.ListActivities(ctx, store.ActivityQuery{From: from.UnixMilli(), To: doneTo,
		Sports: []string{activity.SportRide, activity.SportVirtualRide}})
	if err != nil {
		return nil, err
	}
	for _, x := range acts {
		if d := days[key(x.StartAt)]; d != nil {
			// The plan counts as ridden only once a ride covers it, as Today's
			// tick does; a short spin first leaves the warning up.
			if d.ride != nil && covers(*d.ride, x) {
				d.rideDone = true
			}
			if x.LoadMethod == "power" && x.Intensity >= hardIF {
				d.hardDone = true
			}
		}
	}
	return days, nil
}

// todayInterference fills in a leg day and a hard ride too close together
// around date, if there is one.
func (a *API) todayInterference(ctx context.Context, resp *todayResp, date time.Time) error {
	g, err := a.grouper(ctx)
	if err != nil {
		return err
	}
	days, err := a.trainingDays(ctx, g, date)
	if err != nil {
		return err
	}
	resp.Interference = interferenceOn(days, date)
	return nil
}

// interferenceOn is the clash around date, from days, or nil. Lifting and
// riding hard the same day is left alone: the hard ride first and the
// lifting after is the usual way to keep hard days hard.
func interferenceOn(days map[string]*trainingDay, date time.Time) *interference {
	at := func(n int) *trainingDay {
		if d := days[date.AddDate(0, 0, n).Format("2006-01-02")]; d != nil {
			return d
		}
		return &trainingDay{}
	}
	today, yesterday, tomorrow := at(0), at(-1), at(1)
	ds := date.Format("2006-01-02")
	sets := func(d *trainingDay) string {
		n := d.lowerPlanned
		if d.lifted {
			n = d.lowerDone
		}
		return strconv.Itoa(n) + " sets of legs"
	}
	var it interference
	switch {
	case today.hardPlanned() && yesterday.lifted && yesterday.legDay(): // a plan left unlifted didn't happen
		it.Text = "A leg day yesterday, " + sets(yesterday) + ", and " + intensityWord(today.ride.Intensity) +
			" planned today: power may come up short of the plan."
		if to := rideMoveTo(days, date); to != "" {
			it.Move = &planMove{Kind: "ride", From: ds, To: to}
		}
	case !today.lifted && today.legDay() && tomorrow.hardPlanned():
		it.Text = "A leg day planned today, " + sets(today) + ", the day before " + intensityWord(tomorrow.ride.Intensity) +
			" tomorrow: the ride may suffer for it."
		if to := liftMoveTo(days, date); to != "" {
			it.Move = &planMove{Kind: "strength", From: ds, To: to}
		}
	case !today.lifted && today.legDay() && yesterday.hardDone:
		it.Text = "A hard ride yesterday and a leg day planned today, " + sets(today) + ": the lifting may suffer for it."
		if to := liftMoveTo(days, date); to != "" {
			it.Move = &planMove{Kind: "strength", From: ds, To: to}
		}
	default:
		return nil
	}
	return &it
}

// rideMoveTo is the first day after date a planned ride can move to: one
// with no ride planned and no leg day on it or the day before or after.
func rideMoveTo(days map[string]*trainingDay, date time.Time) string {
	for n := 1; n <= moveDays; n++ {
		k := date.AddDate(0, 0, n).Format("2006-01-02")
		d, before, after := days[k], days[date.AddDate(0, 0, n-1).Format("2006-01-02")], days[date.AddDate(0, 0, n+1).Format("2006-01-02")]
		if d == nil || d.ride != nil || d.legDay() || (before != nil && before.legDay()) || (after != nil && after.legDay()) {
			continue
		}
		return k
	}
	return ""
}

// liftMoveTo is the first day after date a planned leg day can move to:
// one with no lifting planned and no hard ride on it or the day before or
// after.
// Today's own plan, the one moving, doesn't count against the day after.
func liftMoveTo(days map[string]*trainingDay, date time.Time) string {
	for n := 1; n <= moveDays; n++ {
		k := date.AddDate(0, 0, n).Format("2006-01-02")
		d, before, after := days[k], days[date.AddDate(0, 0, n-1).Format("2006-01-02")], days[date.AddDate(0, 0, n+1).Format("2006-01-02")]
		if d == nil || d.lift != nil || d.hard() || (before != nil && before.hard()) || (after != nil && after.hard()) {
			continue
		}
		return k
	}
	return ""
}

// ---- Trends -----------------------------------------------------------------------

// groupWeek is one week's working sets by muscle group.
type groupWeek struct {
	Start string         `json:"start"` // Monday, YYYY-MM-DD
	Sets  map[string]int `json:"sets"`
}

// keySpan is hard planned rides' intensity factor, as a median with how
// many rides it comes from.
type keySpan struct {
	Rides    int      `json:"rides"`
	MedianIF *float64 `json:"median_if,omitempty"`
}

// keyRides sets hard planned rides (threshold and VO2 max, ridden with
// power) ridden the day after a leg day against the rest: a comparison,
// not a cause.
type keyRides struct {
	AfterLegDay keySpan `json:"after_leg_day"`
	Other       keySpan `json:"other"`
}

// muscleTrend is 12 weeks of lifting by muscle group, with the key rides.
type muscleTrend struct {
	Groups any         `json:"groups"`
	Weeks  []groupWeek `json:"weeks"`
	Key    keyRides    `json:"key_rides"`
}

const groupWeeks = 12

// musclesOver counts sets (every finished session's, aliases applied) by
// group for the 12 weeks to now, and compares the key rides among plans
// against rides.
func musclesOver(g strength.Grouper, sets []store.Set, plans []store.RidePlan, rides []store.Activity, now time.Time, loc *time.Location) muscleTrend {
	monday := func(t time.Time) time.Time {
		t = time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, loc)
		return t.AddDate(0, 0, -((int(t.Weekday()) + 6) % 7))
	}
	first := monday(now).AddDate(0, 0, -7*(groupWeeks-1))
	t := muscleTrend{Groups: strength.Groups, Weeks: make([]groupWeek, groupWeeks)}
	for i := range t.Weeks {
		t.Weeks[i] = groupWeek{Start: first.AddDate(0, 0, 7*i).Format("2006-01-02"), Sets: map[string]int{}}
	}
	bySession := map[string][]store.Set{}
	var order []string
	for _, s := range sets {
		if _, ok := bySession[s.SessionID]; !ok {
			order = append(order, s.SessionID)
		}
		bySession[s.SessionID] = append(bySession[s.SessionID], s)
	}
	lower := map[string]int{} // local date → working sets of legs
	for _, id := range order {
		ss := bySession[id]
		by := g.SetsByGroup(ss)
		at := time.UnixMilli(ss[0].StartedAt).In(loc)
		lower[at.Format("2006-01-02")] += strength.LowerSets(by)
		i := int(math.Round(monday(at).Sub(first).Hours()/24)) / 7
		if at.Before(first) || i < 0 || i >= groupWeeks {
			continue
		}
		for k, n := range by {
			t.Weeks[i].Sets[k] += n
		}
	}

	byDay := map[string][]store.Activity{}
	for _, x := range rides {
		if activity.IsRide(x.Sport) {
			d := time.UnixMilli(x.StartAt).In(loc).Format("2006-01-02")
			byDay[d] = append(byDay[d], x)
		}
	}
	var after, other []float64
	for _, p := range plans {
		if p.Intensity != "threshold" && p.Intensity != "vo2" {
			continue
		}
		best := longest(byDay[p.Date])
		if best == nil || best.LoadMethod != "power" || best.Intensity <= 0 {
			continue
		}
		d, _ := time.ParseInLocation("2006-01-02", p.Date, loc)
		if lower[d.AddDate(0, 0, -1).Format("2006-01-02")] >= strength.HeavyLowerSets {
			after = append(after, best.Intensity)
		} else {
			other = append(other, best.Intensity)
		}
	}
	span := func(v []float64) keySpan {
		s := keySpan{Rides: len(v)}
		if len(v) > 0 {
			m := math.Round(median(v)*100) / 100
			s.MedianIF = &m
		}
		return s
	}
	t.Key = keyRides{AfterLegDay: span(after), Other: span(other)}
	return t
}
