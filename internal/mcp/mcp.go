// Package mcp serves Domestique's data to Claude over the Model Context
// Protocol, Streamable HTTP transport, at a single path (/mcp), as the Outpost
// portal requires. Session state lives in Mcp-Session-Id, never cookies.
//
// Tools are thin: each runs the REST handler it mirrors, so MCP and REST can
// never disagree.
package mcp

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"time"

	"domestique/internal/checkin"
	"domestique/internal/sleep"
)

type Server struct {
	// API is the /v1 handler tools call through.
	API     http.Handler
	Version string
}

type rpcReq struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type rpcErr struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type rpcResp struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcErr         `json:"error,omitempty"`
}

type tool struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
	Annotations map[string]any `json:"annotations,omitempty"`
	call        func(s *Server, r *http.Request, args map[string]any) (any, error)
}

func obj(props map[string]any, required ...string) map[string]any {
	m := map[string]any{"type": "object", "properties": props}
	if len(required) > 0 {
		m["required"] = required
	}
	return m
}

// eveningKeys are the evening log's items, as the sleep package lists them.
func eveningKeys() []string {
	out := make([]string, len(sleep.EveningItems))
	for i, it := range sleep.EveningItems {
		out[i] = it.Key
	}
	return out
}

func num(desc string) map[string]any { return map[string]any{"type": "number", "description": desc} }
func str(desc string) map[string]any { return map[string]any{"type": "string", "description": desc} }

var readOnly = map[string]any{"readOnlyHint": true}

var tools = []tool{
	{
		Name: "get_today",
		Description: "Today at a glance: morning recovery (Whoop), last night's sleep, steps so far (Whoop, all day, not only workouts), training form (fitness/fatigue/form), " +
			"this week's load by day, the planned strength session with today's prescribed weights, the planned ride (once ridden, " +
			"check says whether it was ridden as planned), interference (a leg day the day before a planned threshold or " +
			"VO2 max ride, or a hard ride the day before a planned leg day, with a move to offer through move_planned_workout), " +
			"goal (the event being trained for and the form the plan leaves on the day; get_goal has the whole projection), " +
			"a readiness call (framed as the taper inside two weeks of the goal), " +
			"and checkin: a recent workout the athlete hasn't said how it went (ask with save_checkin).",
		InputSchema: obj(map[string]any{"date": str("Local date YYYY-MM-DD; defaults to today")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			q := url.Values{}
			if d, ok := a["date"].(string); ok && d != "" {
				q.Set("date", d)
			}
			return s.get(r, "/v1/today", q)
		},
	},
	{
		Name: "get_recent_activities",
		Description: "Activities (rides, indoor rides, strength, runs) newest first, merged across Wahoo, Zwift, Whoop, Strava " +
			"and the app. Each has duration, distance, TSS, intensity, power and HR summary, and which sources recorded it.",
		InputSchema: obj(map[string]any{
			"days":  num("How many days back (default 14, max 365)"),
			"sport": map[string]any{"type": "string", "enum": []string{"all", "ride", "strength", "other"}},
		}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			days := intArg(a, "days", 14, 1, 365)
			q := url.Values{"limit": {"200"}, "from": {strconv.FormatInt(time.Now().AddDate(0, 0, -days).UnixMilli(), 10)}}
			if sp, ok := a["sport"].(string); ok && sp != "all" {
				q.Set("sport", sp)
			}
			return s.get(r, "/v1/activities", q)
		},
	},
	{
		Name: "get_activity_detail",
		Description: "One activity in depth: metrics (avg/normalized/max power, kJ, HR, cadence, ascent; on a steady ride of an " +
			"hour or so with power and HR, durability: efficiency factor ef, NP per beat, and decoupling_pct, how far " +
			"power per beat fell from the first half to the second, under 5 reading as durable), power curve against " +
			"the athlete's prior best, time in power and HR zones, per-source records, and for strength sessions per-set " +
			"heart rate, peak and recovery, and muscle_groups: working sets by group (legs, posterior, push, pull, core). When Outpost provides AI models it also carries a short note on the workout, " +
			"tags and a fact read from the athlete's own descriptions, and per-set effort with a session debrief. " +
			"checkin is how the athlete said it felt, the questions it gets, and session RPE load (srpe). " +
			"planned, on the day's longest ride when a ride was planned that day, sets the plan against it: minutes, " +
			"TSS and intensity factor ridden, ridden_as (the plan intensity it came out at, by power or heart rate; " +
			"threshold and vo2 count as one), time in the planned intensity's zone, as_planned, and a one-line verdict. " +
			"On a planned Zwift route it also has distance_km and climb_m ridden, and off_route when they don't match the route, which is then not as planned. " +
			"Streams are omitted unless include_stream is true (then ~120 points).",
		InputSchema: obj(map[string]any{
			"id":             str("Activity ID from get_recent_activities"),
			"include_stream": map[string]any{"type": "boolean"},
		}, "id"),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			id, _ := a["id"].(string)
			v, err := s.get(r, "/v1/activities/"+url.PathEscape(id), nil)
			if err != nil {
				return nil, err
			}
			m, ok := v.(map[string]any)
			if !ok {
				return v, nil
			}
			if inc, _ := a["include_stream"].(bool); !inc {
				delete(m, "stream")
			} else if st, ok := m["stream"].(map[string]any); ok {
				thin(st, 120)
			}
			if sum, ok := m["strength"].(map[string]any); ok {
				delete(sum, "hr") // the per-set stats carry the story
			}
			return m, nil
		},
	},
	{
		Name: "get_week_note",
		Description: "The directeur sportif's note on one finished Monday-to-Sunday training week, written by the LLM Outpost " +
			"provides from that week's load, lifting, recovery and sleep. note is null when no model is available or the week " +
			"was empty; pending means it's being written, so ask again in a minute.",
		InputSchema: obj(map[string]any{"week": str("The week's Monday, YYYY-MM-DD; defaults to last week")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			q := url.Values{}
			if wk, ok := a["week"].(string); ok && wk != "" {
				q.Set("week", wk)
			}
			return s.get(r, "/v1/week-note", q)
		},
	},
	{
		Name: "get_training_load",
		Description: "Daily training load: TSS (split ride / strength / other), fitness (CTL, 42-day), fatigue (ATL, 7-day), " +
			"form (TSB) and hours, plus the athlete's current FTP, max HR and where each came from.",
		InputSchema: obj(map[string]any{"days": num("Days of history (default 42, max 730)")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/load", url.Values{"days": {strconv.Itoa(intArg(a, "days", 42, 1, 730))}})
		},
	},
	{
		Name: "get_recovery",
		Description: "Whoop morning recovery (score, HRV, resting HR), sleep (time asleep, sleep performance) and daily steps by day. " +
			"Steps count the whole day, not only workouts; a day's total runs from falling asleep the night before to falling asleep that night, " +
			"and partial: true marks a day still being counted.",
		InputSchema: obj(map[string]any{"days": num("Days of history (default 14, max 365)")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/recovery", url.Values{"days": {strconv.Itoa(intArg(a, "days", 14, 1, 365))}})
		},
	},
	{
		Name: "get_sleep",
		Description: "Whoop nights and naps by wake-up date: time asleep, in bed and awake; light, deep (slow wave) and REM; " +
			"disturbances, cycles, respiratory rate, efficiency, consistency and sleep performance %; and Whoop's sleep need " +
			"split into baseline, debt, recent strain and nap credit (seconds). Naps are listed apart; a date's night is its main sleep.",
		InputSchema: obj(map[string]any{
			"from": str("First wake-up date, YYYY-MM-DD (default 13 days before to)"),
			"to":   str("Last wake-up date, YYYY-MM-DD (default today); at most 400 days after from"),
		}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			q := url.Values{}
			for _, k := range []string{"from", "to"} {
				if v, ok := a[k].(string); ok && v != "" {
					q.Set(k, v)
				}
			}
			return s.get(r, "/v1/sleep", q)
		},
	},
	{
		Name: "get_sleep_trends",
		Description: "The athlete's sleep picture: last night with its naps and the norms from the 28 nights before " +
			"(respiratory rate, deep, REM, efficiency); each night of the last 2, 4 or 12 weeks against need with bed and wake " +
			"times; median bed and wake time and how far nights stray from them; the last seven nights' debt against " +
			"baseline need; and, over a year, median next-morning recovery after nights more than an hour short against " +
			"the rest, and median hours asleep after heavy training days (load at least 1.5x fitness) against the rest. " +
			"Comparisons are medians with counts, ready only with five nights a side; they say nothing about cause.",
		InputSchema: obj(map[string]any{"weeks": num("Weeks of nights to list: 2, 4 or 12 (default 2)")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			w := intArg(a, "weeks", 2, 2, 12)
			switch {
			case w >= 12:
				w = 12
			case w >= 4:
				w = 4
			default:
				w = 2
			}
			return s.get(r, "/v1/sleep/trends", url.Values{"weeks": {strconv.Itoa(w)}})
		},
	},
	{
		Name: "get_evening",
		Description: "The athlete's evening log for a date: what they did before that night (caffeine after 2 pm, alcohol, " +
			"late meal, screens in bed, stressed, ill). logged false means unknown, which is not the same as a clear evening.",
		InputSchema: obj(map[string]any{"date": str("The evening, YYYY-MM-DD (its night ends the next day)")}, "date"),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			d, err := dateArg(a)
			if err != nil {
				return nil, err
			}
			return s.get(r, "/v1/evenings/"+d, nil)
		},
	},
	{
		Name: "save_evening",
		Description: "Log an evening from the athlete's words: every item that applied, or an empty list for a clear evening " +
			"(nothing of note). It replaces that evening's log. Only logged evenings count when the Sleep screen compares " +
			"nights; late training is filled in from workouts, so don't ask about it.",
		InputSchema: obj(map[string]any{
			"date": str("The evening, YYYY-MM-DD, today or before"),
			"items": map[string]any{"type": "array", "description": "What applied",
				"items": map[string]any{"type": "string", "enum": eveningKeys()}},
		}, "date", "items"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			d, err := dateArg(a)
			if err != nil {
				return nil, err
			}
			items, _ := a["items"].([]any)
			if items == nil {
				items = []any{}
			}
			return s.send(r, http.MethodPut, "/v1/evenings/"+d, map[string]any{"items": items})
		},
	},
	{
		Name: "get_trends",
		Description: "Long-term trends: power curve (all-time and last 90 days, with the ride that set each best), FTP by " +
			"month, weekly volume for 26 weeks, lift PRs (estimated 1RM) with history, and aerobic durability over 12 " +
			"weeks: each endurance ride's efficiency factor and decoupling, with medians for the last 4 weeks against " +
			"weeks 5 to 12 (a rising ef and falling decoupling mean the base is building), and plans: rides planned " +
			"over the last 4 and 12 weeks against what was ridden (as planned, harder, easier, cut short, missed), " +
			"with each planned ride's outcome, and muscle_groups: working sets by group each week for 12 weeks, with " +
			"key_rides, the median intensity factor of planned threshold and VO2 max rides ridden the day after a leg day " +
			"(6 or more sets of legs and posterior chain) against the rest, a comparison and not a cause.",
		InputSchema: obj(map[string]any{}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/trends", nil)
		},
	},
	{
		Name: "get_gear",
		Description: "Bikes and their wearing parts (chain, tyres, cassette, brake pads): distance and hours on each, " +
			"wear against the replace-at distance, and status ok/soon/due; sensors such as a chest strap with battery " +
			"hours used against expected life; reminders for anything due; and Strava gear names that match no bike. " +
			"Distances are metres, computed from the rides assigned to each bike.",
		InputSchema: obj(map[string]any{}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/gear", nil)
		},
	},
	{
		Name:        "list_templates",
		Description: "Strength templates the athlete can be planned onto: exercises, sets, reps, weights and rest.",
		InputSchema: obj(map[string]any{}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/templates", nil)
		},
	},
	{
		Name: "save_template",
		Description: "Create or replace a strength template. Weights are the starting point; the app adds load " +
			"automatically when every set hits its reps. Limits: 1-30 exercises, 1-20 sets each, reps 1-100, " +
			"weight_kg 0-1000 in 0.25 kg steps (0 is bodyweight), rest_seconds 0-900. " +
			"Circuits and supersets: give adjacent exercises the same circuit key (at least two exercises); the athlete does " +
			"one set of each in turn, one round per set. Set each circuit's rounds and rest between rounds in circuits " +
			"(e.g. [{\"key\":\"a\",\"rounds\":4,\"round_rest_seconds\":90}]) and give its exercises one set each: " +
			"the set is repeated for every round. In a circuit, an exercise's rest_seconds is the rest after it before the " +
			"next one, usually 0. For as many rounds as possible (AMRAP), send amrap true instead of rounds: each exercise " +
			"keeps one set, the target for every round, and in the session each round lines up on its own until the athlete " +
			"ends the circuit. Give an AMRAP a time cap with cap_seconds (60-3600, e.g. 600 for AMRAP 10:00): it then ends on its " +
			"own that long after its first set starts; 0 takes the cap off. Reading a template returns each circuit's rounds " +
			"(or amrap and any cap_seconds) and round_rest_seconds, and amrap and cap_seconds on each exercise of an AMRAP " +
			"circuit; when saving a template you read, keep them on its exercises (or send " +
			"circuits again), or the circuit becomes one round.",
		InputSchema: obj(map[string]any{
			"id":   str("Stable ID: letters, digits, dashes"),
			"name": str("Display name, e.g. 'Lower B'"),
			"exercises": map[string]any{"type": "array", "items": obj(map[string]any{
				"name":         str("Exercise name"),
				"rest_seconds": num("Rest after each set; in a circuit, rest after this exercise (round_rest_seconds sets the rest after the last)"),
				"notes":        str("Optional cue"),
				"circuit":      str("Optional circuit key, e.g. 'a': adjacent exercises sharing it form a circuit"),
				"amrap":        map[string]any{"type": "boolean", "description": "True on every exercise of an as-many-rounds-as-possible circuit (each then has one set); keep it when re-saving"},
				"cap_seconds":  num("An AMRAP circuit's time cap, the same on every exercise in it; keep it when re-saving"),
				"sets": map[string]any{"type": "array", "items": obj(map[string]any{
					"reps": num("Target reps"), "weight_kg": num("Target weight; 0 for bodyweight"),
				}, "reps", "weight_kg")},
			}, "name", "sets", "rest_seconds")},
			"circuits": map[string]any{"type": "array", "items": obj(map[string]any{
				"key":                str("The circuit key its exercises share"),
				"rounds":             num("How many rounds: 1-20. Each exercise's single set is repeated this many times. Leave out when amrap is true"),
				"amrap":              map[string]any{"type": "boolean", "description": "As many rounds as possible instead of a set number. To go back, send rounds (amrap false is optional then)"},
				"round_rest_seconds": num("Rest after each round, 0-900"),
				"cap_seconds":        num("AMRAP only: end the circuit this long after its first set starts, 60-3600; 0 for no cap"),
			}, "key")},
		}, "id", "name", "exercises"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			id, _ := a["id"].(string)
			return s.send(r, http.MethodPut, "/v1/templates/"+url.PathEscape(id), a)
		},
	},
	{
		Name: "delete_template",
		Description: "Delete a strength template. Past sessions keep their own copy, so history is unaffected. " +
			"Refused if the template is planned for today or later, unless clear_plans is true (then those plans are cleared).",
		InputSchema: obj(map[string]any{
			"id":          str("Template ID"),
			"clear_plans": map[string]any{"type": "boolean", "description": "Also clear today's and future plans of this template"},
		}, "id"),
		Annotations: map[string]any{"destructiveHint": true},
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			id, _ := a["id"].(string)
			q := url.Values{}
			if c, _ := a["clear_plans"].(bool); c {
				q.Set("clear_plans", "1")
			}
			if _, err := s.do(r, http.MethodDelete, "/v1/templates/"+url.PathEscape(id), q, nil); err != nil {
				return nil, err
			}
			return map[string]any{"deleted": id}, nil
		},
	},
	{
		Name: "merge_strength_sessions",
		Description: "Merge two finished strength sessions from the same day into one, when one workout was saved as two " +
			"(say a circuit stopped after a round, then started again). The earlier session is kept: exercises with the same " +
			"name carry on (1 round then 3 more becomes 4 rounds), others are added after. Heart rate, load and any Whoop " +
			"recording follow. It can't be undone. Session IDs are the session_id of strength activities.",
		InputSchema: obj(map[string]any{"first": str("Session ID"), "second": str("The other session's ID")}, "first", "second"),
		Annotations: map[string]any{"destructiveHint": true},
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			first, _ := a["first"].(string)
			return s.send(r, http.MethodPost, "/v1/sessions/"+url.PathEscape(first)+"/merge", map[string]any{"with": a["second"]})
		},
	},
	{
		Name:        "plan_strength_session",
		Description: "Plan a template for a date. It appears on the athlete's Today screen with prescribed weights.",
		InputSchema: obj(map[string]any{"date": str("YYYY-MM-DD"), "template_id": str("Template ID")}, "date", "template_id"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			d, _ := a["date"].(string)
			return s.send(r, http.MethodPut, "/v1/plans/"+url.PathEscape(d), map[string]any{"template_id": a["template_id"]})
		},
	},
	{
		Name:        "get_checkin",
		Description: "How the athlete said a workout went (their check-in), the questions that fit it, and session RPE load (srpe = CR-10 effort x minutes). Give activity_id, or session_id for a lifting session.",
		InputSchema: obj(map[string]any{"activity_id": str("Activity ID"), "session_id": str("Lifting session ID, instead of activity_id")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			path, err := checkInPath(a)
			if err != nil {
				return nil, err
			}
			return s.get(r, path, nil)
		},
	},
	{
		Name: "save_checkin",
		Description: "Record how a workout went, from the athlete's answers in chat. Only the answers given change; the rest stay. " +
			"Ask the questions get_checkin lists, one tap each, in plain words: how hard (effort), legs, whether it went to plan, " +
			"anything hurting (and where, for a niggle or pain), fuel and energy. Answers feed the debriefs, the week note and the next day's readiness.",
		InputSchema: obj(map[string]any{
			"activity_id": str("Activity ID"),
			"session_id":  str("Lifting session ID, instead of activity_id"),
			"effort":      map[string]any{"type": "string", "enum": checkin.Answers[checkin.Effort]},
			"legs":        map[string]any{"type": "string", "enum": checkin.Answers[checkin.Legs]},
			"plan":        map[string]any{"type": "string", "enum": checkin.Answers[checkin.Plan]},
			"pain":        map[string]any{"type": "string", "enum": checkin.Answers[checkin.Pain]},
			"where":       map[string]any{"type": "array", "items": map[string]any{"type": "string", "enum": checkin.BodyParts}, "description": "Where, with a niggle or pain"},
			"fuel":        map[string]any{"type": "string", "enum": checkin.Answers[checkin.Fuel]},
			"notes":       str("The athlete's own words, if any"),
		}),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			path, err := checkInPath(a)
			if err != nil {
				return nil, err
			}
			cur, err := s.get(r, path, nil)
			if err != nil {
				return nil, err
			}
			body := map[string]any{}
			if m, ok := cur.(map[string]any); ok {
				if c, ok := m["checkin"].(map[string]any); ok {
					body = c
				}
			}
			for _, k := range []string{"effort", "legs", "plan", "pain", "where", "fuel", "notes"} {
				if v, ok := a[k]; ok {
					body[k] = v
				}
			}
			delete(body, "skipped")
			return s.send(r, http.MethodPut, path, body)
		},
	},
	{
		Name: "plan_ride",
		Description: "Plan a bike ride for a date (one per day, beside any strength session; planning again replaces it). " +
			"It appears on the athlete's Today screen, is ticked off once a ride that day lasts 80% of the planned time, and on a low-recovery " +
			"morning Today suggests an easier version. Name it for what to ride, e.g. a Zwift workout, or \"Endurance, rolling\". " +
			"To ride a Zwift route, pass its slug from find_zwift_routes as route: the plan then carries its distance and climbing, " +
			"and name, kind and duration_min can be left out (duration_min is estimated from the athlete's recent indoor rides).",
		InputSchema: obj(map[string]any{
			"date":         str("YYYY-MM-DD"),
			"name":         str("What to ride, at most 80 characters"),
			"kind":         map[string]any{"type": "string", "enum": []string{"indoor", "outdoor"}},
			"duration_min": num("Planned length in minutes, 10-600"),
			"intensity":    map[string]any{"type": "string", "enum": []string{"recovery", "endurance", "tempo", "threshold", "vo2"}, "description": "How hard, overall"},
			"tss":          num("Target TSS, if there is one"),
			"notes":        str("Anything else: the intervals, the route, fuelling"),
			"route":        str("Slug of a Zwift route, from find_zwift_routes; indoor rides only"),
			"laps":         num("Laps of the route, 1-20 (default 1); more than 1 only when the route is a loop"),
		}, "date"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			d, _ := a["date"].(string)
			body := map[string]any{}
			for _, k := range []string{"name", "kind", "duration_min", "intensity", "tss", "notes", "route", "laps"} {
				if v, ok := a[k]; ok {
					body[k] = v
				}
			}
			return s.send(r, http.MethodPut, "/v1/ride-plans/"+url.PathEscape(d), body)
		},
	},
	{
		Name: "find_zwift_routes",
		Description: "Find Zwift cycling routes by name, world, distance or climbing, to plan with plan_ride. Distances and climbing in the filters are for one lap " +
			"with the lead-in. Each route has its lap and lead-in distance and climbing, whether it can be ridden for laps (loop), and about how " +
			"many minutes the lead-in and each lap take this athlete.",
		InputSchema: obj(map[string]any{
			"q":           str("Words in the route's name or world, e.g. \"jungle\" or \"watopia\""),
			"min_km":      num("Shortest, in km"),
			"max_km":      num("Longest, in km"),
			"min_climb_m": num("Least climbing, in metres"),
			"max_climb_m": num("Most climbing, in metres"),
			"limit":       num("Most routes to return, 1-400 (default 30)"),
		}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			q := url.Values{"limit": {strconv.Itoa(intArg(a, "limit", 30, 1, 400))}}
			if v, _ := a["q"].(string); v != "" {
				q.Set("q", v)
			}
			for _, k := range []string{"min_km", "max_km", "min_climb_m", "max_climb_m"} {
				if v, ok := a[k].(float64); ok {
					q.Set(k, strconv.FormatFloat(v, 'f', -1, 64))
				}
			}
			return s.get(r, "/v1/zwift/routes", q)
		},
	},
	{
		Name:        "get_planned_rides",
		Description: "List the bike rides planned from a date (default today) to another (default two weeks on, at most 62 days).",
		InputSchema: obj(map[string]any{"from": str("YYYY-MM-DD"), "to": str("YYYY-MM-DD")}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			q := url.Values{}
			for _, k := range []string{"from", "to"} {
				if v, _ := a[k].(string); v != "" {
					q.Set(k, v)
				}
			}
			return s.do(r, http.MethodGet, "/v1/ride-plans", q, nil)
		},
	},
	{
		Name:        "clear_planned_ride",
		Description: "Remove the bike ride planned for a date.",
		InputSchema: obj(map[string]any{"date": str("YYYY-MM-DD")}, "date"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			d, _ := a["date"].(string)
			if _, err := s.do(r, http.MethodDelete, "/v1/ride-plans/"+url.PathEscape(d), nil, nil); err != nil {
				return nil, err
			}
			return map[string]any{"cleared": d}, nil
		},
	},
	{
		Name: "get_goal",
		Description: "The goal event the athlete is training for, if any, with the plan run forward to it: fitness, fatigue and form " +
			"(on_the_day, projected from planned rides and strength sessions; days with nothing planned count as rest), whether that " +
			"form lands in the range wanted, the steepest week of the build (steep above 7 CTL a week), and the phase " +
			"(build, taper inside 14 days, final_week, day, past). Once past, on_the_day is what form was, against the forecasts recorded before it. " +
			"Plan backwards from the date: check it after planning rides.",
		InputSchema: obj(map[string]any{}),
		Annotations: readOnly,
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			return s.get(r, "/v1/goal", nil)
		},
	},
	{
		Name: "set_goal",
		Description: "Set the goal event: a date (today to a year on), a name, and the form (TSB) wanted on the day, +5 to +15 unless said. " +
			"Replaces any other goal. Today frames its call as the taper inside two weeks of it.",
		InputSchema: obj(map[string]any{
			"date":     str("YYYY-MM-DD"),
			"name":     str("The event, at most 80 characters"),
			"form_min": num("Lowest form wanted on the day, default 5"),
			"form_max": num("Highest form wanted on the day, default 15"),
		}, "date", "name"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			body := map[string]any{}
			for _, k := range []string{"date", "name", "form_min", "form_max"} {
				if v, ok := a[k]; ok {
					body[k] = v
				}
			}
			return s.send(r, http.MethodPut, "/v1/goal", body)
		},
	},
	{
		Name:        "clear_goal",
		Description: "Remove the goal event.",
		InputSchema: obj(map[string]any{}),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			if _, err := s.do(r, http.MethodDelete, "/v1/goal", nil, nil); err != nil {
				return nil, err
			}
			return map[string]any{"cleared": true}, nil
		},
	},
	{
		Name: "move_planned_workout",
		Description: "Move the ride or strength session planned for one date to another, keeping it the same plan " +
			"(a time block for it in a calendar moves too). Refused when the new day already has one of that kind.",
		InputSchema: obj(map[string]any{
			"kind": map[string]any{"type": "string", "enum": []string{"ride", "strength"}},
			"from": str("YYYY-MM-DD, the day it is planned now"),
			"to":   str("YYYY-MM-DD, the day to move it to"),
		}, "kind", "from", "to"),
		call: func(s *Server, r *http.Request, a map[string]any) (any, error) {
			from, _ := a["from"].(string)
			base := "/v1/plans/"
			if k, _ := a["kind"].(string); k == "ride" {
				base = "/v1/ride-plans/"
			}
			return s.send(r, http.MethodPost, base+url.PathEscape(from)+"/move", map[string]any{"to": a["to"]})
		},
	},
}

// checkInPath is the REST path of the check-in a tool call names.
func checkInPath(a map[string]any) (string, error) {
	if id, _ := a["session_id"].(string); id != "" {
		return "/v1/sessions/" + url.PathEscape(id) + "/checkin", nil
	}
	if id, _ := a["activity_id"].(string); id != "" {
		return "/v1/activities/" + url.PathEscape(id) + "/checkin", nil
	}
	return "", errors.New("give activity_id or session_id")
}

// dateArg is the "date" argument, checked to be YYYY-MM-DD before it goes
// into the inner REST call's path.
func dateArg(a map[string]any) (string, error) {
	d, _ := a["date"].(string)
	if _, err := time.Parse("2006-01-02", d); err != nil {
		return "", errors.New("date must be YYYY-MM-DD")
	}
	return d, nil
}

func intArg(a map[string]any, k string, def, lo, hi int) int {
	v, ok := a[k].(float64)
	if !ok {
		return def
	}
	return max(lo, min(hi, int(v)))
}

// thin keeps every nth sample of each array in a stream map.
func thin(st map[string]any, n int) {
	for k, v := range st {
		arr, ok := v.([]any)
		if !ok || len(arr) <= n {
			continue
		}
		step := len(arr) / n
		out := make([]any, 0, n+1)
		for i := 0; i < len(arr); i += step {
			out = append(out, arr[i])
		}
		st[k] = out
	}
}

// ---- Calling through to REST -------------------------------------------------------

func (s *Server) do(r *http.Request, method, path string, q url.Values, body any) (any, error) {
	u := path
	if len(q) > 0 {
		u += "?" + q.Encode()
	}
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			return nil, err
		}
	}
	req := httptest.NewRequestWithContext(r.Context(), method, u, &buf)
	// Carry the caller's identity: the gateway already authenticated this
	// request, and the inner handler must see the same user.
	for _, h := range []string{"X-Outpost-User", "X-Outpost-Identity", "X-Forwarded-Host", "X-Forwarded-Proto"} {
		if v := r.Header.Get(h); v != "" {
			req.Header.Set(h, v)
		}
	}
	req.Host = r.Host
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	s.API.ServeHTTP(rec, req)
	var v any
	if rec.Body.Len() > 0 {
		if err := json.Unmarshal(rec.Body.Bytes(), &v); err != nil {
			return nil, fmt.Errorf("unexpected response from %s", path)
		}
	}
	if rec.Code >= 400 {
		if m, ok := v.(map[string]any); ok {
			if e, ok := m["error"].(string); ok {
				return nil, fmt.Errorf("%s", e)
			}
		}
		return nil, fmt.Errorf("%s failed: %d", path, rec.Code)
	}
	return v, nil
}

func (s *Server) get(r *http.Request, path string, q url.Values) (any, error) {
	return s.do(r, http.MethodGet, path, q, nil)
}

func (s *Server) send(r *http.Request, method, path string, body any) (any, error) {
	return s.do(r, method, path, nil, body)
}

// ---- Transport ------------------------------------------------------------------------

const maxBatch = 32

var supported = []string{"2025-06-18", "2025-03-26", "2024-11-05"}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodPost:
	case http.MethodDelete:
		w.WriteHeader(http.StatusOK) // sessions are stateless; nothing to end
		return
	default:
		// No server-initiated stream: GET is not offered (spec permits 405).
		w.Header().Set("Allow", "POST, DELETE")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4<<20)
	var raw json.RawMessage
	if err := json.NewDecoder(r.Body).Decode(&raw); err != nil {
		writeRPC(w, rpcResp{JSONRPC: "2.0", ID: json.RawMessage("null"), Error: &rpcErr{-32700, "parse error"}})
		return
	}
	// Batches (2025-03-26) are accepted for older clients.
	if len(raw) > 0 && raw[0] == '[' {
		var reqs []rpcReq
		if err := json.Unmarshal(raw, &reqs); err != nil {
			writeRPC(w, rpcResp{JSONRPC: "2.0", ID: json.RawMessage("null"), Error: &rpcErr{-32600, "invalid request"}})
			return
		}
		// Each call can run a full REST handler (get_trends scans every
		// ride): bound the work one HTTP request can ask for.
		if len(reqs) > maxBatch {
			writeRPC(w, rpcResp{JSONRPC: "2.0", ID: json.RawMessage("null"), Error: &rpcErr{-32600, fmt.Sprintf("batch larger than %d", maxBatch)}})
			return
		}
		var out []rpcResp
		for _, q := range reqs {
			if resp, ok := s.handle(w, r, q); ok {
				out = append(out, resp)
			}
		}
		if len(out) == 0 {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		writeRPC(w, out)
		return
	}
	var q rpcReq
	if err := json.Unmarshal(raw, &q); err != nil {
		writeRPC(w, rpcResp{JSONRPC: "2.0", ID: json.RawMessage("null"), Error: &rpcErr{-32600, "invalid request"}})
		return
	}
	resp, ok := s.handle(w, r, q)
	if !ok {
		w.WriteHeader(http.StatusAccepted) // a notification
		return
	}
	writeRPC(w, resp)
}

func (s *Server) handle(w http.ResponseWriter, r *http.Request, q rpcReq) (rpcResp, bool) {
	if len(q.ID) == 0 {
		return rpcResp{}, false // notifications (initialized, cancelled) need no reply
	}
	resp := rpcResp{JSONRPC: "2.0", ID: q.ID}
	switch q.Method {
	case "initialize":
		var p struct {
			ProtocolVersion string `json:"protocolVersion"`
		}
		_ = json.Unmarshal(q.Params, &p)
		version := supported[0]
		for _, v := range supported {
			if v == p.ProtocolVersion {
				version = v
			}
		}
		b := make([]byte, 16)
		_, _ = rand.Read(b)
		w.Header().Set("Mcp-Session-Id", hex.EncodeToString(b))
		resp.Result = map[string]any{
			"protocolVersion": version,
			"capabilities":    map[string]any{"tools": map[string]any{"listChanged": false}},
			"serverInfo":      map[string]any{"name": "domestique", "title": "Domestique", "version": s.Version},
			"instructions": "Domestique holds one athlete's training: rides (Wahoo, Zwift, Strava history), strength " +
				"sessions logged live in the app, and Whoop recovery and sleep. Start with get_today; use " +
				"get_training_load for fitness and fatigue, and get_activity_detail to analyse a session. " +
				"TSS on rides is power-based against the FTP in force that day; strength load comes from Whoop " +
				"strain or heart rate.",
		}
	case "ping":
		resp.Result = map[string]any{}
	case "tools/list":
		resp.Result = map[string]any{"tools": tools}
	case "tools/call":
		var p struct {
			Name      string         `json:"name"`
			Arguments map[string]any `json:"arguments"`
		}
		if err := json.Unmarshal(q.Params, &p); err != nil {
			resp.Error = &rpcErr{-32602, "invalid params"}
			break
		}
		var t *tool
		for i := range tools {
			if tools[i].Name == p.Name {
				t = &tools[i]
			}
		}
		if t == nil {
			resp.Error = &rpcErr{-32602, "unknown tool " + p.Name}
			break
		}
		if p.Arguments == nil {
			p.Arguments = map[string]any{}
		}
		v, err := t.call(s, r, p.Arguments)
		if err != nil {
			resp.Result = map[string]any{"isError": true, "content": []any{map[string]any{"type": "text", "text": err.Error()}}}
			break
		}
		b, _ := json.Marshal(v)
		resp.Result = map[string]any{
			"content":           []any{map[string]any{"type": "text", "text": string(b)}},
			"structuredContent": wrap(v),
		}
	default:
		resp.Error = &rpcErr{-32601, "method not found: " + q.Method}
	}
	return resp, true
}

// structuredContent must be an object.
func wrap(v any) any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return map[string]any{"items": v}
}

func writeRPC(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}
