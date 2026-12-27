package api

import (
	"context"
	"errors"
	"fmt"
	"math"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"domestique/internal/activity"
	"domestique/internal/load"
	"domestique/internal/store"
	"domestique/internal/strength"
)

// A goal is the one event the athlete is training for. The fitness model
// looks backwards; the goal runs it forwards from the planned rides and
// lifts to the day, says what form that leaves, warns of a steep build, and
// inside two weeks frames Today's call as the taper.

const (
	taperDays      = 14  // the taper starts two weeks out
	finalDays      = 7   // the last week
	steepRamp      = 7.0 // fitness gained in a week beyond which a build is steep
	goalMaxDays    = 365 // how far ahead a goal can be
	defaultFormMin = 5
	defaultFormMax = 15
	liftLookback   = 56 // days of lifting a planned session's load is judged from
)

func (a *API) registerGoal(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/goal", a.getGoal)
	mux.HandleFunc("PUT /v1/goal", a.putGoal)
	mux.HandleFunc("DELETE /v1/goal", a.deleteGoal)
}

// goalView is the goal and what the plan makes of it.
type goalView struct {
	store.Goal
	DaysOut int    `json:"days_out"` // negative once past
	Phase   string `json:"phase"`    // build | taper | final_week | day | past
	// OnTheDay is the model on the goal day: projected from the plan until
	// it is past, then what it was.
	OnTheDay *load.Day `json:"on_the_day,omitempty"`
	Form     string    `json:"form,omitempty"` // under | in | over the range wanted
	// PlannedTo is the last day with a ride or lift planned; the days after
	// it, up to the goal, count as rest (RestDays of them).
	PlannedTo string  `json:"planned_to,omitempty"`
	RestDays  int     `json:"rest_days"`
	MaxRamp   float64 `json:"max_ramp"`            // the steepest fitness rise over 7 days
	RampWeek  string  `json:"ramp_week,omitempty"` // the day that week ends
	Steep     bool    `json:"steep"`
	// LiftTSS is what a planned strength session counts for: the median of
	// the last eight weeks' sessions.
	LiftTSS float64    `json:"lift_tss"`
	Days    []load.Day `json:"days,omitempty"` // the projection, today to the goal
	Lines   []string   `json:"lines"`          // what to say, in order
}

func (a *API) getGoal(w http.ResponseWriter, r *http.Request) {
	v, err := a.goalNow(r.Context(), a.localToday(r))
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"goal": v})
}

func (a *API) putGoal(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Date    string `json:"date"`
		Name    string `json:"name"`
		FormMin *int   `json:"form_min"`
		FormMax *int   `json:"form_max"`
	}
	if !readJSON(w, r, &body) {
		return
	}
	g := store.Goal{Date: body.Date, Name: strings.TrimSpace(body.Name), FormMin: defaultFormMin, FormMax: defaultFormMax}
	if body.FormMin != nil {
		g.FormMin = *body.FormMin
	}
	if body.FormMax != nil {
		g.FormMax = *body.FormMax
	}
	today := a.localToday(r)
	if msg := goalProblem(g, today); msg != "" {
		writeErr(w, http.StatusBadRequest, msg)
		return
	}
	ctx := r.Context()
	if old, err := a.Store.GetGoal(ctx); err == nil && old.Date == g.Date {
		g.Forecasts = old.Forecasts // the same day: what was expected of it still stands
	}
	g.UpdatedAt = time.Now().UnixMilli()
	if err := a.Store.PutGoal(ctx, g); err != nil {
		a.fail(w, r, err)
		return
	}
	v, err := a.goalNow(ctx, today)
	if err != nil {
		a.fail(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"goal": v})
}

func (a *API) deleteGoal(w http.ResponseWriter, r *http.Request) {
	if err := a.Store.DeleteGoal(r.Context()); err != nil {
		a.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// localToday is the athlete's day: ?today= from the device when given,
// else the server's.
func (a *API) localToday(r *http.Request) time.Time {
	loc := a.loc()
	if d := r.URL.Query().Get("today"); validDate(d) {
		if t, err := time.ParseInLocation("2006-01-02", d, loc); err == nil {
			return t
		}
	}
	n := time.Now().In(loc)
	return time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, loc)
}

func goalProblem(g store.Goal, today time.Time) string {
	d, err := time.ParseInLocation("2006-01-02", g.Date, today.Location())
	switch {
	case !validDate(g.Date) || err != nil:
		return "date must be YYYY-MM-DD"
	case d.Before(today):
		return "date must be today or later"
	case d.After(today.AddDate(0, 0, goalMaxDays)):
		return "date must be within a year"
	case g.Name == "" || utf8.RuneCountInString(g.Name) > 80:
		return "name must be 1-80 characters"
	case g.FormMin < -30 || g.FormMax > 40 || g.FormMin >= g.FormMax:
		return "form_min and form_max must be from -30 to +40, min below max"
	}
	return ""
}

// goalNow is the goal as of today, or nil when there is none. Once in each
// stretch before the day it records the form projected, for the score after.
func (a *API) goalNow(ctx context.Context, today time.Time) (*goalView, error) {
	g, err := a.Store.GetGoal(ctx)
	if errors.Is(err, store.ErrNotFound) {
		return nil, nil
	} else if err != nil {
		return nil, err
	}
	v, err := a.goalOn(ctx, g, today)
	if err != nil {
		return nil, err
	}
	if b := forecastBucket(v.DaysOut); b != "" && v.OnTheDay != nil {
		if _, done := g.Forecasts[b]; !done {
			if g.Forecasts == nil {
				g.Forecasts = map[string]store.Forecast{}
			}
			g.Forecasts[b] = store.Forecast{DaysOut: v.DaysOut, TSB: v.OnTheDay.TSB}
			if err := a.Store.PutGoal(ctx, g); err != nil {
				return nil, err
			}
			v.Forecasts = g.Forecasts
		}
	}
	return &v, nil
}

// forecastBucket is the stretch before the day a projection is recorded in.
func forecastBucket(daysOut int) string {
	switch {
	case daysOut >= 8 && daysOut <= 14:
		return "14"
	case daysOut >= 2 && daysOut <= 7:
		return "7"
	case daysOut == 1:
		return "1"
	}
	return ""
}

// goalOn works out the goal as seen from today.
func (a *API) goalOn(ctx context.Context, g store.Goal, today time.Time) (goalView, error) {
	loc := today.Location()
	v := goalView{Goal: g, Lines: []string{}}
	day, err := time.ParseInLocation("2006-01-02", g.Date, loc)
	if err != nil {
		return v, err
	}
	v.DaysOut = int(math.Round(day.Sub(today).Hours() / 24))
	v.Phase = goalPhase(v.DaysOut)
	if v.DaysOut < 0 {
		series, err := load.Daily(ctx, a.Store, day, day, loc)
		if err != nil {
			return v, err
		}
		if len(series) == 1 {
			v.OnTheDay = &series[0]
			v.Form = formAgainst(series[0].TSB, g)
		}
		v.Lines = pastLines(v)
		return v, nil
	}

	// The model to the end of yesterday, and what today has brought so far.
	series, err := load.Daily(ctx, a.Store, today.AddDate(0, 0, -1), today, loc)
	if err != nil {
		return v, err
	}
	var start, now load.Day
	if len(series) == 2 {
		start, now = series[0], series[1]
	}
	todayS := today.Format("2006-01-02")
	rides, err := a.Store.RidePlansBetween(ctx, todayS, g.Date)
	if err != nil {
		return v, err
	}
	lifts, err := a.Store.LiftPlansBetween(ctx, todayS, g.Date)
	if err != nil {
		return v, err
	}
	if len(lifts) > 0 {
		if v.LiftTSS, err = a.liftLoad(ctx, today); err != nil {
			return v, err
		}
	}
	loads := make([]float64, v.DaysOut+1)
	loads[0] = now.TSS
	index := func(date string) int {
		d, err := time.ParseInLocation("2006-01-02", date, loc)
		if err != nil {
			return -1
		}
		return int(math.Round(d.Sub(today).Hours() / 24))
	}
	// Today's planned ride is in already once a ride lasts 80% of it, as
	// Today's tick has it; until then, a shorter ride is load on top.
	todayRides, err := a.Store.ListActivities(ctx, store.ActivityQuery{From: today.UnixMilli(), To: today.AddDate(0, 0, 1).UnixMilli() - 1,
		Sports: []string{activity.SportRide, activity.SportVirtualRide}})
	if err != nil {
		return v, err
	}
	best := longest(todayRides)
	for _, p := range rides {
		i := index(p.Date)
		if i < 0 || i >= len(loads) || (i == 0 && best != nil && covers(p, *best)) {
			continue
		}
		tss := float64(p.TSS)
		if tss == 0 {
			tss = estTSS(p.DurationMin, p.Intensity)
		}
		loads[i] += tss
		v.PlannedTo = max(v.PlannedTo, p.Date)
	}
	for _, p := range lifts {
		i := index(p.Date)
		if i < 0 || i >= len(loads) || (i == 0 && now.StrengthTSS > 0) {
			continue
		}
		loads[i] += v.LiftTSS
		v.PlannedTo = max(v.PlannedTo, p.Date)
	}
	v.Days = load.Project(start.CTL, start.ATL, today, loads)
	on := v.Days[len(v.Days)-1]
	v.OnTheDay = &on
	v.Form = formAgainst(on.TSB, g)
	if v.PlannedTo == "" {
		v.RestDays = v.DaysOut
	} else {
		v.RestDays = v.DaysOut - index(v.PlannedTo)
	}

	// The steepest week, counting yesterday's fitness as where it starts.
	ctl := make([]float64, 0, len(v.Days)+1)
	ctl = append(ctl, start.CTL)
	for _, d := range v.Days {
		ctl = append(ctl, d.CTL)
	}
	for j := 7; j < len(ctl); j++ {
		if r := ctl[j] - ctl[j-7]; r > v.MaxRamp {
			v.MaxRamp, v.RampWeek = math.Round(r*10)/10, v.Days[j-1].Date
		}
	}
	v.Steep = v.MaxRamp > steepRamp
	v.Lines = goalLines(v)
	return v, nil
}

// liftLoad is what a planned strength session should count for: the median
// load of the sessions in the last eight weeks that have one.
func (a *API) liftLoad(ctx context.Context, today time.Time) (float64, error) {
	acts, err := a.Store.ListActivities(ctx, store.ActivityQuery{From: today.AddDate(0, 0, -liftLookback).UnixMilli(), To: today.UnixMilli() - 1,
		Sports: []string{activity.SportStrength}})
	if err != nil {
		return 0, err
	}
	var tss []float64
	for _, x := range acts {
		if x.TSS > 0 {
			tss = append(tss, x.TSS)
		}
	}
	if len(tss) == 0 {
		return 0, nil
	}
	return math.Round(median(tss)), nil
}

func goalPhase(daysOut int) string {
	switch {
	case daysOut < 0:
		return "past"
	case daysOut == 0:
		return "day"
	case daysOut <= finalDays:
		return "final_week"
	case daysOut <= taperDays:
		return "taper"
	}
	return "build"
}

func formAgainst(tsb float64, g store.Goal) string {
	switch {
	case tsb < float64(g.FormMin):
		return "under"
	case tsb > float64(g.FormMax):
		return "over"
	}
	return "in"
}

func formRange(g store.Goal) string { return fmt.Sprintf("%+d to %+d", g.FormMin, g.FormMax) }

func shortDay(date string) string {
	t, err := time.Parse("2006-01-02", date)
	if err != nil {
		return date
	}
	return t.Format("Mon 2 Jan")
}

// goalLines say what the projection means, most important first.
func goalLines(v goalView) []string {
	var out []string
	on, g := v.OnTheDay, v.Goal
	when := "On the day"
	if v.Phase == "day" {
		when = "Today"
	}
	switch v.Form {
	case "in":
		out = append(out, fmt.Sprintf("%s the plan comes to form %+.0f, inside the %s you want.", when, on.TSB, formRange(g)))
	case "under":
		out = append(out, fmt.Sprintf("%s the plan comes to form %+.0f, under the %s you want: ease off sooner, or plan less in the last fortnight.", when, on.TSB, formRange(g)))
	case "over":
		out = append(out, fmt.Sprintf("%s the plan comes to form %+.0f, over the %s you want: that much rest costs fitness.", when, on.TSB, formRange(g)))
	}
	switch {
	case v.Phase == "day":
	case v.PlannedTo == "":
		out = append(out, "Nothing is planned before it yet, so every day counts as rest.")
	case v.RestDays > 1:
		out = append(out, fmt.Sprintf("Nothing is planned after %s, so the %d days after it count as rest.", shortDay(v.PlannedTo), v.RestDays))
	}
	if v.Steep {
		out = append(out, fmt.Sprintf("Fitness climbs %.0f in the week to %s; more than %.0f a week is a steep build.", v.MaxRamp, shortDay(v.RampWeek), steepRamp))
	}
	switch v.Phase {
	case "taper":
		out = append(out, "In the taper: keep some intensity, cut the volume by about a third.")
	case "final_week":
		out = append(out, "Final week: short rides with a few hard openers, the rest easy, and the weights light.")
	}
	return out
}

// pastLines score the day against what the plan expected of it.
func pastLines(v goalView) []string {
	if v.OnTheDay == nil {
		return []string{}
	}
	g := v.Goal
	var out []string
	switch v.Form {
	case "in":
		out = append(out, fmt.Sprintf("Form on the day was %+.0f, inside the %s you wanted.", v.OnTheDay.TSB, formRange(g)))
	case "under":
		out = append(out, fmt.Sprintf("Form on the day was %+.0f, under the %s you wanted.", v.OnTheDay.TSB, formRange(g)))
	case "over":
		out = append(out, fmt.Sprintf("Form on the day was %+.0f, over the %s you wanted.", v.OnTheDay.TSB, formRange(g)))
	}
	for _, b := range []string{"7", "14", "1"} {
		if f, ok := g.Forecasts[b]; ok {
			out = append(out, fmt.Sprintf("%d days out the plan pointed to %+.0f.", f.DaysOut, f.TSB))
			break
		}
	}
	return out
}

// goalCall frames today's call around the goal once the taper starts. The
// last week never calls for a heavier top set.
func goalCall(r *strength.Readiness, v *goalView) {
	if v == nil {
		return
	}
	switch v.Phase {
	case "day":
		r.Title = "Race day"
		r.Detail = v.Name + " is today. " + r.Detail
	case "final_week":
		if r.Level == "push" {
			r.Level = "normal"
			r.Detail = strings.Replace(r.Detail, "A good day for intensity or a heavier top set.", "Good legs: keep any intensity short and the weights where they are.", 1)
		}
		if v.DaysOut == 1 {
			r.Detail += " " + v.Name + " is tomorrow: keep it short, a few openers at most."
		} else {
			r.Detail += fmt.Sprintf(" %d days to %s: keep it short and save the legs.", v.DaysOut, v.Name)
		}
	case "taper":
		r.Detail += fmt.Sprintf(" %d days to %s: in the taper, keep the intensity and trim the volume.", v.DaysOut, v.Name)
	}
}
