package api

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"domestique/internal/store"
)

func testAPI(t *testing.T) (*API, *store.Store, http.Handler) {
	t.Helper()
	st, err := store.Open(context.Background(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { st.Close() })
	a := &API{Store: st, Log: slog.New(slog.DiscardHandler), Loc: time.UTC}
	mux := http.NewServeMux()
	a.Register(mux)
	return a, st, mux
}

func call(t *testing.T, h http.Handler, method, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	w := httptest.NewRecorder()
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	h.ServeHTTP(w, r)
	return w
}

const squat = `{"name":"Lower","exercises":[{"name":"Back squat","rest_seconds":180,
	"sets":[{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100}]}]}`

func TestPutTemplateValidates(t *testing.T) {
	_, _, h := testAPI(t)
	cases := []struct {
		name, body, want string
	}{
		{"no name", `{"name":"  ","exercises":[{"name":"Squat","sets":[{"reps":5,"weight_kg":100}]}]}`, "name is required"},
		{"no exercises", `{"name":"A","exercises":[]}`, "at least one exercise"},
		{"no sets", `{"name":"A","exercises":[{"name":"Squat","sets":[]}]}`, "at least one set"},
		{"unnamed exercise", `{"name":"A","exercises":[{"name":"","sets":[{"reps":5,"weight_kg":0}]}]}`, "exercise 1 needs a name"},
		{"zero reps", `{"name":"A","exercises":[{"name":"Squat","sets":[{"reps":0,"weight_kg":100}]}]}`, "reps must be 1-100"},
		{"too many reps", `{"name":"A","exercises":[{"name":"Squat","sets":[{"reps":101,"weight_kg":100}]}]}`, "reps must be 1-100"},
		{"heavy", `{"name":"A","exercises":[{"name":"Squat","sets":[{"reps":5,"weight_kg":1000.25}]}]}`, "0-1000"},
		{"negative", `{"name":"A","exercises":[{"name":"Squat","sets":[{"reps":5,"weight_kg":-2.5}]}]}`, "0-1000"},
		{"off step", `{"name":"A","exercises":[{"name":"Squat","sets":[{"reps":5,"weight_kg":100.1}]}]}`, "steps of 0.25"},
		{"long rest", `{"name":"A","exercises":[{"name":"Squat","rest_seconds":901,"sets":[{"reps":5,"weight_kg":100}]}]}`, "rest_seconds"},
	}
	for _, c := range cases {
		w := call(t, h, "PUT", "/v1/templates/t1", c.body)
		if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s, want 400 with %q", c.name, w.Code, w.Body.String(), c.want)
		}
	}
	if w := call(t, h, "PUT", "/v1/templates/bad%20id", squat); w.Code != http.StatusBadRequest {
		t.Errorf("bad id: %d", w.Code)
	}

	// Good: names trimmed, quarter-kilo steps and bodyweight accepted, and a
	// prescription note sent back by a client is not stored.
	body := `{"name":" Upper ","exercises":[{"name":" Curl ","rest_seconds":60,"change":"Up 2.5 kg",
		"sets":[{"reps":10,"weight_kg":12.25},{"reps":10,"weight_kg":0}]}]}`
	w := call(t, h, "PUT", "/v1/templates/t1", body)
	if w.Code != http.StatusOK {
		t.Fatalf("good template: %d %s", w.Code, w.Body.String())
	}
	var got store.Template
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/t1", "").Body.Bytes(), &got)
	if got.Name != "Upper" || got.Exercises[0].Name != "Curl" || got.Exercises[0].Change != "" || got.Exercises[0].Sets[0].WeightKg != 12.25 {
		t.Fatalf("stored %+v", got)
	}
}

func TestDeleteTemplate(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	for _, id := range []string{"a", "b"} {
		if w := call(t, h, "PUT", "/v1/templates/"+id, squat); w.Code != http.StatusOK {
			t.Fatal(w.Body.String())
		}
	}
	// A past session of "a" must survive the template.
	fin := int64(2_000_000)
	plan := []store.Exercise{{Name: "Back squat", Sets: []store.TargetSet{{Reps: 5, WeightKg: 100}}}}
	if err := st.PutSession(ctx, store.Session{ID: "s1", TemplateID: "a", Name: "Lower", Plan: plan, StartedAt: 1_000_000, FinishedAt: &fin, UpdatedAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.PutPlan(ctx, "2026-11-01", "a"); err != nil { // past
		t.Fatal(err)
	}
	if err := st.PutPlan(ctx, "2026-11-03", "a"); err != nil { // today
		t.Fatal(err)
	}

	w := call(t, h, "DELETE", "/v1/templates/a?date=2026-11-03", "")
	if w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "today's plan") {
		t.Fatalf("today's plan: %d %s, want 409", w.Code, w.Body.String())
	}
	if w := call(t, h, "DELETE", "/v1/templates/a?date=2026-11-02", ""); w.Code != http.StatusConflict || !strings.Contains(w.Body.String(), "2026-11-03") {
		t.Fatalf("future plan: %d %s", w.Code, w.Body.String())
	}
	// Planned only in the past: deletes, and the past plan goes with it.
	if w := call(t, h, "DELETE", "/v1/templates/a?date=2026-11-04", ""); w.Code != http.StatusNoContent {
		t.Fatalf("past plan only: %d %s", w.Code, w.Body.String())
	}
	if _, err := st.GetPlan(ctx, "2026-11-03"); err != store.ErrNotFound {
		t.Fatalf("plan left behind: %v", err)
	}
	if s, err := st.GetSession(ctx, "s1"); err != nil || s.Plan[0].Name != "Back squat" {
		t.Fatalf("history lost: %v", err)
	}
	if w := call(t, h, "DELETE", "/v1/templates/a", ""); w.Code != http.StatusNotFound {
		t.Fatalf("again: %d", w.Code)
	}

	// clear_plans=1 clears today's plan and deletes.
	if err := st.PutPlan(ctx, "2026-11-03", "b"); err != nil {
		t.Fatal(err)
	}
	if w := call(t, h, "DELETE", "/v1/templates/b?date=2026-11-03&clear_plans=1", ""); w.Code != http.StatusNoContent {
		t.Fatalf("clear_plans: %d %s", w.Code, w.Body.String())
	}
	if _, err := st.GetPlan(ctx, "2026-11-03"); err != store.ErrNotFound {
		t.Fatalf("today's plan not cleared: %v", err)
	}
	if w := call(t, h, "GET", "/v1/plans/2026-11-03", ""); !strings.Contains(w.Body.String(), `"template_id":null`) {
		t.Fatalf("GET plan: %s", w.Body.String())
	}
}

func TestPrescribedTemplate(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	if w := call(t, h, "PUT", "/v1/templates/lower", squat); w.Code != http.StatusOK {
		t.Fatal(w.Body.String())
	}
	// Last session hit every set at 100 kg.
	start := time.Date(2026, 10, 31, 9, 0, 0, 0, time.UTC).UnixMilli()
	fin := start + 900_000
	plan := []store.Exercise{{Name: "Back squat", Sets: make([]store.TargetSet, 3)}}
	if err := st.PutSession(ctx, store.Session{ID: "s1", TemplateID: "other", Name: "X", Plan: plan, StartedAt: start, FinishedAt: &fin, UpdatedAt: 1}); err != nil {
		t.Fatal(err)
	}
	for i, id := range []string{"x1", "x2", "x3"} {
		b := start + int64(i)*200_000
		if err := st.PutSet(ctx, store.Set{ID: id, SessionID: "s1", ExerciseName: "Back squat", SetIndex: i,
			TargetReps: 5, Reps: 5, WeightKg: 100, StartedAt: b, EndedAt: b + 30_000, UpdatedAt: 1}); err != nil {
			t.Fatal(err)
		}
	}
	type resp struct {
		Plan      store.Template         `json:"plan"`
		Template  store.Template         `json:"template"`
		Readiness struct{ Level string } `json:"readiness"`
	}
	get := func() resp {
		w := call(t, h, "GET", "/v1/templates/lower/prescribed?date=2026-11-03", "")
		if w.Code != http.StatusOK {
			t.Fatalf("%d %s", w.Code, w.Body.String())
		}
		var r resp
		_ = json.Unmarshal(w.Body.Bytes(), &r)
		return r
	}
	r := get()
	if ex := r.Plan.Exercises[0]; ex.Sets[0].WeightKg != 105 || !strings.HasPrefix(ex.Change, "Up 5 kg") {
		t.Fatalf("not progressed: %+v", ex)
	}
	if r.Template.Exercises[0].Sets[0].WeightKg != 100 {
		t.Fatalf("raw template changed: %+v", r.Template)
	}

	// A red recovery holds the weight and drops a set, as Today would.
	if err := st.PutRecovery(ctx, store.Recovery{Date: "2026-11-03", Score: 20, Source: "test"}); err != nil {
		t.Fatal(err)
	}
	r = get()
	if ex := r.Plan.Exercises[0]; r.Readiness.Level != "easy" || ex.Sets[0].WeightKg != 100 || len(ex.Sets) != 2 {
		t.Fatalf("easy day: %s %+v", r.Readiness.Level, ex)
	}

	if w := call(t, h, "GET", "/v1/templates/nope/prescribed", ""); w.Code != http.StatusNotFound {
		t.Fatalf("missing: %d", w.Code)
	}
	if w := call(t, h, "GET", "/v1/templates/lower/prescribed?date=nov", ""); w.Code != http.StatusBadRequest {
		t.Fatalf("bad date: %d", w.Code)
	}

	// The list says when each template was last done, and suggestions carry
	// the last session's weight.
	var rows []struct {
		ID         string `json:"id"`
		LastDoneAt *int64 `json:"last_done_at"`
	}
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates", "").Body.Bytes(), &rows)
	if len(rows) != 1 || rows[0].LastDoneAt != nil {
		t.Fatalf("list: %+v", rows)
	}
	var ex []struct {
		Name string            `json:"name"`
		Sets []store.TargetSet `json:"sets"`
	}
	_ = json.Unmarshal(call(t, h, "GET", "/v1/exercises", "").Body.Bytes(), &ex)
	if len(ex) != 1 || ex[0].Name != "Back squat" || len(ex[0].Sets) != 3 || ex[0].Sets[0].WeightKg != 100 {
		t.Fatalf("exercises: %+v", ex)
	}
}

func TestPutTemplateCircuits(t *testing.T) {
	_, _, h := testAPI(t)
	set := `{"reps":10,"weight_kg":20}`
	ex := func(name, circuit string, sets int) string {
		s := strings.TrimSuffix(strings.Repeat(set+",", sets), ",")
		return `{"name":"` + name + `","circuit":"` + circuit + `","rest_seconds":0,"sets":[` + s + `]}`
	}
	tpl := func(exs ...string) string {
		return `{"name":"Circuit","exercises":[` + strings.Join(exs, ",") + `]}`
	}
	cases := []struct {
		name, body, want string
	}{
		{"alone", tpl(ex("Row", "a", 3), ex("Squat", "", 3)), "circuit a needs at least two exercises"},
		{"split", tpl(ex("Row", "a", 3), ex("Press", "a", 3), ex("Squat", "", 3), ex("Curl", "a", 3)), "next to each other"},
		{"uneven", tpl(ex("Row", "a", 3), ex("Press", "a", 2)), "same number of sets"},
		{"bad key", tpl(ex("Row", "a b", 3), ex("Press", "a b", 3)), "circuit must be"},
	}
	for _, c := range cases {
		w := call(t, h, "PUT", "/v1/templates/c1", c.body)
		if w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s, want 400 with %q", c.name, w.Code, w.Body.String(), c.want)
		}
	}

	body := tpl(ex("Row", "a", 3), ex("Press", " a ", 3), ex("Squat", "", 5), ex("Curl", "b", 2), ex("Dip", "b", 2))
	if w := call(t, h, "PUT", "/v1/templates/c1", body); w.Code != http.StatusOK {
		t.Fatalf("good circuit template: %d %s", w.Code, w.Body.String())
	}
	var got store.Template
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/c1", "").Body.Bytes(), &got)
	cs := store.Circuits(got.Exercises)
	if len(cs) != 2 || cs[0] != (store.Circuit{Key: "a", Start: 0, End: 2}) || cs[1] != (store.Circuit{Key: "b", Start: 3, End: 5}) {
		t.Fatalf("circuits %+v", cs)
	}
	if cs[0].Rounds(got.Exercises) != 3 {
		t.Fatalf("rounds %d", cs[0].Rounds(got.Exercises))
	}
}

// A circuit's rounds and rest between rounds can be sent as a circuit, not
// as per-exercise sets, and come back on every read.
func TestPutTemplateCircuitRounds(t *testing.T) {
	_, _, h := testAPI(t)
	body := `{"name":"Finisher","exercises":[
		{"name":"Swing","circuit":"a","rest_seconds":0,"sets":[{"reps":15,"weight_kg":24}]},
		{"name":"Push-up","circuit":"a","rest_seconds":15,"sets":[{"reps":12,"weight_kg":0}]},
		{"name":"Squat","rest_seconds":120,"sets":[{"reps":5,"weight_kg":100},{"reps":5,"weight_kg":100}]}],
		"circuits":[{"key":"a","rounds":4,"round_rest_seconds":90}]}`
	if w := call(t, h, "PUT", "/v1/templates/fin", body); w.Code != http.StatusOK {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	var got store.Template
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/fin", "").Body.Bytes(), &got)
	if len(got.Exercises[0].Sets) != 4 || len(got.Exercises[1].Sets) != 4 || got.Exercises[1].Sets[3].Reps != 12 {
		t.Fatalf("sets %+v, want each set repeated for 4 rounds", got.Exercises)
	}
	if got.Exercises[1].RestSeconds != 90 || got.Exercises[0].RestSeconds != 0 || len(got.Exercises[2].Sets) != 2 {
		t.Fatalf("exercises %+v, want 90 s after the last of the circuit, the rest untouched", got.Exercises)
	}
	if len(got.Circuits) != 1 || got.Circuits[0].Key != "a" || got.Circuits[0].Rounds != 4 || *got.Circuits[0].RoundRestSeconds != 90 {
		t.Fatalf("circuits %+v", got.Circuits)
	}
	var list []store.Template
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates", "").Body.Bytes(), &list)
	if len(list) != 1 || len(list[0].Circuits) != 1 || list[0].Circuits[0].Rounds != 4 {
		t.Fatalf("list %+v, want circuits there too", list)
	}

	// Sending back what was read (sets already expanded) saves unchanged;
	// rounds alone leave the round rest as it was.
	again, _ := json.Marshal(got)
	if w := call(t, h, "PUT", "/v1/templates/fin", string(again)); w.Code != http.StatusOK {
		t.Fatalf("round trip: %d %s", w.Code, w.Body)
	}
	got.Circuits = []store.CircuitSpec{{Key: "a", Rounds: 4}}
	again, _ = json.Marshal(got)
	_ = json.Unmarshal(call(t, h, "PUT", "/v1/templates/fin", string(again)).Body.Bytes(), &got)
	if got.Exercises[1].RestSeconds != 90 {
		t.Fatalf("rest %d, want 90 kept", got.Exercises[1].RestSeconds)
	}

	for _, c := range []struct{ circuits, want string }{
		{`[{"key":"a","rounds":3}]`, "has 3 rounds, but Swing has 4 sets"},
		{`[{"key":"z","rounds":3}]`, "no exercise is in circuit z"},
		{`[{"key":"a","rounds":21}]`, "rounds must be 1-20"},
		{`[{"key":"a","round_rest_seconds":901}]`, "round_rest_seconds must be 0-900"},
		{`[{"key":"a"},{"key":"a"}]`, "listed twice"},
	} {
		got.Circuits = nil
		b, _ := json.Marshal(got)
		b = []byte(strings.Replace(string(b), `"updated_at"`, `"circuits":`+c.circuits+`,"updated_at"`, 1))
		if w := call(t, h, "PUT", "/v1/templates/fin", string(b)); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s, want 400 with %q", c.circuits, w.Code, w.Body, c.want)
		}
	}
}

// A circuit can be as many rounds as possible: one set per exercise, the
// target for every round, read back as amrap rather than a round count.
func TestPutTemplateCircuitAmrap(t *testing.T) {
	_, _, h := testAPI(t)
	body := `{"name":"Finisher","exercises":[
		{"name":"Swing","circuit":"a","rest_seconds":0,"sets":[{"reps":15,"weight_kg":24},{"reps":15,"weight_kg":24}]},
		{"name":"Push-up","circuit":"a","rest_seconds":15,"sets":[{"reps":12,"weight_kg":0},{"reps":12,"weight_kg":0}]}],
		"circuits":[{"key":"a","amrap":true,"round_rest_seconds":60}]}`
	// Different sets would be lost to AMRAP's one: refused, not dropped.
	if w := call(t, h, "PUT", "/v1/templates/fin", strings.Replace(body, `{"reps":12,"weight_kg":0}]`, `{"reps":10,"weight_kg":0}]`, 1)); w.Code != http.StatusBadRequest ||
		!strings.Contains(w.Body.String(), "Push-up has different sets") {
		t.Fatalf("different sets: %d %s, want 400", w.Code, w.Body)
	}
	w := call(t, h, "PUT", "/v1/templates/fin", body)
	if w.Code != http.StatusOK {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	var got store.Template
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/fin", "").Body.Bytes(), &got)
	if len(got.Exercises[0].Sets) != 1 || len(got.Exercises[1].Sets) != 1 || got.Exercises[1].Sets[0].Reps != 12 {
		t.Fatalf("sets %+v, want each exercise's one set", got.Exercises)
	}
	if !got.Exercises[0].Amrap || !got.Exercises[1].Amrap || got.Exercises[1].RestSeconds != 60 {
		t.Fatalf("exercises %+v, want both amrap, 60 s between rounds", got.Exercises)
	}
	if c := got.Circuits; len(c) != 1 || c[0].Rounds != 0 || c[0].Amrap == nil || !*c[0].Amrap {
		t.Fatalf("circuits %+v, want amrap and no rounds", c)
	}

	// What was read saves unchanged; amrap false and rounds make it a set
	// number of rounds again.
	again, _ := json.Marshal(got)
	if w := call(t, h, "PUT", "/v1/templates/fin", string(again)); w.Code != http.StatusOK {
		t.Fatalf("round trip: %d %s", w.Code, w.Body)
	}
	off := false
	got.Circuits = []store.CircuitSpec{{Key: "a", Rounds: 3, Amrap: &off}}
	again, _ = json.Marshal(got)
	got = store.Template{} // a fresh read: amrap false is left out
	_ = json.Unmarshal(call(t, h, "PUT", "/v1/templates/fin", string(again)).Body.Bytes(), &got)
	if got.Exercises[0].Amrap || len(got.Exercises[0].Sets) != 3 || got.Circuits[0].Amrap != nil || got.Circuits[0].Rounds != 3 {
		t.Fatalf("template %+v, want 3 rounds, not amrap", got)
	}

	// Rounds alone, sent back over a read of an AMRAP circuit, turn it off;
	// amrap false without rounds is refused.
	_ = call(t, h, "PUT", "/v1/templates/fin", body)
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/fin", "").Body.Bytes(), &got)
	got.Circuits = []store.CircuitSpec{{Key: "a", Rounds: 4}}
	again, _ = json.Marshal(got)
	w = call(t, h, "PUT", "/v1/templates/fin", string(again))
	var four store.Template
	_ = json.Unmarshal(w.Body.Bytes(), &four)
	if w.Code != http.StatusOK || four.Exercises[0].Amrap || len(four.Exercises[1].Sets) != 4 {
		t.Fatalf("rounds over amrap: %d %s, want 4 rounds", w.Code, w.Body)
	}
	_ = call(t, h, "PUT", "/v1/templates/fin", body)
	_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/fin", "").Body.Bytes(), &got)
	got.Circuits = []store.CircuitSpec{{Key: "a", Amrap: &off}}
	again, _ = json.Marshal(got)
	if w := call(t, h, "PUT", "/v1/templates/fin", string(again)); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "give its rounds too") {
		t.Fatalf("amrap false alone: %d %s, want 400", w.Code, w.Body)
	}

	for _, c := range []struct{ name, body, want string }{
		{"both", `{"name":"F","exercises":[{"name":"A","circuit":"a","rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]},
			{"name":"B","circuit":"a","rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]}],
			"circuits":[{"key":"a","rounds":3,"amrap":true}]}`, "rounds or amrap, not both"},
		{"straight", `{"name":"F","exercises":[{"name":"A","amrap":true,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]}]}`,
			"amrap is for circuits"},
		{"mixed", `{"name":"F","exercises":[{"name":"A","circuit":"a","amrap":true,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]},
			{"name":"B","circuit":"a","rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]}]}`, "every exercise in it or none"},
		{"sets", `{"name":"F","exercises":[{"name":"A","circuit":"a","amrap":true,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0},{"reps":5,"weight_kg":0}]},
			{"name":"B","circuit":"a","amrap":true,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0},{"reps":5,"weight_kg":0}]}]}`, "give each exercise one set"},
	} {
		if w := call(t, h, "PUT", "/v1/templates/bad", c.body); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s, want 400 with %q", c.name, w.Code, w.Body, c.want)
		}
	}
}

// A time cap boxes an AMRAP circuit: set on the circuit, it lands on every
// exercise, reads back, and goes when the circuit stops being AMRAP.
func TestPutTemplateCircuitAmrapCap(t *testing.T) {
	_, _, h := testAPI(t)
	body := func(circuit string) string {
		return `{"name":"Finisher","exercises":[
		{"name":"Swing","circuit":"a","rest_seconds":0,"sets":[{"reps":15,"weight_kg":24}]},
		{"name":"Push-up","circuit":"a","rest_seconds":15,"sets":[{"reps":12,"weight_kg":0}]}],
		"circuits":[` + circuit + `]}`
	}
	var got store.Template
	w := call(t, h, "PUT", "/v1/templates/fin", body(`{"key":"a","amrap":true,"cap_seconds":600}`))
	if w.Code != http.StatusOK {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	if got.Exercises[0].CapSeconds != 600 || got.Exercises[1].CapSeconds != 600 {
		t.Fatalf("exercises %+v, want a 600 s cap on both", got.Exercises)
	}
	if c := got.Circuits[0]; c.CapSeconds == nil || *c.CapSeconds != 600 {
		t.Fatalf("circuit %+v, want cap_seconds 600", c)
	}
	// What was read saves unchanged.
	again, _ := json.Marshal(got)
	if w := call(t, h, "PUT", "/v1/templates/fin", string(again)); w.Code != http.StatusOK {
		t.Fatalf("round trip: %d %s", w.Code, w.Body)
	}
	// 0 takes the cap off; a number of rounds takes it off with AMRAP.
	for _, c := range []string{`{"key":"a","cap_seconds":0}`, `{"key":"a","rounds":3}`} {
		_ = call(t, h, "PUT", "/v1/templates/fin", body(`{"key":"a","amrap":true,"cap_seconds":600}`))
		got = store.Template{}
		_ = json.Unmarshal(call(t, h, "GET", "/v1/templates/fin", "").Body.Bytes(), &got)
		got.Circuits = nil
		again, _ := json.Marshal(got)
		var raw map[string]any
		_ = json.Unmarshal(again, &raw)
		raw["circuits"] = []json.RawMessage{json.RawMessage(c)}
		again, _ = json.Marshal(raw)
		w := call(t, h, "PUT", "/v1/templates/fin", string(again))
		var off store.Template
		_ = json.Unmarshal(w.Body.Bytes(), &off)
		if w.Code != http.StatusOK || off.Exercises[0].CapSeconds != 0 || off.Exercises[1].CapSeconds != 0 || off.Circuits[0].CapSeconds != nil {
			t.Fatalf("%s: %d %s, want no cap", c, w.Code, w.Body)
		}
	}

	for _, c := range []struct{ name, body, want string }{
		{"short", body(`{"key":"a","amrap":true,"cap_seconds":30}`), "cap_seconds must be 60-3600"},
		{"long", body(`{"key":"a","amrap":true,"cap_seconds":3601}`), "cap_seconds must be 60-3600"},
		{"not amrap", body(`{"key":"a","rounds":3,"cap_seconds":600}`), "not a number of rounds"},
		{"no amrap", body(`{"key":"a","cap_seconds":600}`), "give amrap true too"},
		{"amrap off", body(`{"key":"a","amrap":false,"cap_seconds":600}`), "give amrap true too"},
		{"exercise", `{"name":"F","exercises":[{"name":"A","circuit":"a","cap_seconds":600,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]},
			{"name":"B","circuit":"a","rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]}]}`, "cap_seconds is for AMRAP circuits"},
		{"differ", `{"name":"F","exercises":[{"name":"A","circuit":"a","amrap":true,"cap_seconds":600,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]},
			{"name":"B","circuit":"a","amrap":true,"cap_seconds":300,"rest_seconds":0,"sets":[{"reps":5,"weight_kg":0}]}]}`, "the same on every exercise"},
	} {
		if w := call(t, h, "PUT", "/v1/templates/bad", c.body); w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%s: %d %s, want 400 with %q", c.name, w.Code, w.Body, c.want)
		}
	}
}

// An AMRAP session logs a set a round: suggestions offer the one set its
// plan had, not the round count.
func TestExercisesAmrapSuggestion(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	plan := []store.Exercise{
		{Name: "Swing", Circuit: "a", Amrap: true, Sets: []store.TargetSet{{Reps: 15, WeightKg: 24}}},
		{Name: "Push-up", Circuit: "a", Amrap: true, Sets: []store.TargetSet{{Reps: 12}}}}
	fin := int64(5_000_000)
	if err := st.PutSession(ctx, store.Session{ID: "s1", TemplateID: "fin", Name: "Finisher", Plan: plan,
		StartedAt: 1000, FinishedAt: &fin, UpdatedAt: 1}); err != nil {
		t.Fatal(err)
	}
	at := int64(10_000)
	for r := range 25 {
		for i, e := range plan {
			if err := st.PutSet(ctx, store.Set{ID: fmt.Sprint(e.Name, r), SessionID: "s1", ExerciseIndex: i, ExerciseName: e.Name,
				SetIndex: r, TargetReps: e.Sets[0].Reps, Reps: e.Sets[0].Reps, WeightKg: e.Sets[0].WeightKg,
				StartedAt: at, EndedAt: at + 20_000, UpdatedAt: 1}); err != nil {
				t.Fatal(err)
			}
			at += 30_000
		}
	}
	var ex []struct {
		Name string            `json:"name"`
		Sets []store.TargetSet `json:"sets"`
	}
	_ = json.Unmarshal(call(t, h, "GET", "/v1/exercises", "").Body.Bytes(), &ex)
	if len(ex) != 2 || len(ex[0].Sets) != 1 || len(ex[1].Sets) != 1 {
		t.Fatalf("exercises %+v, want one set each", ex)
	}
}

// A lift done straight and in an AMRAP circuit in one session: the
// straight sets decide the suggestion, not the rounds.
func TestExercisesMixedAmrapSuggestion(t *testing.T) {
	_, st, h := testAPI(t)
	ctx := context.Background()
	plan := []store.Exercise{
		{Name: "Push-up", Sets: []store.TargetSet{{Reps: 10}, {Reps: 10}, {Reps: 10}}},
		{Name: "Swing", Circuit: "a", Amrap: true, Sets: []store.TargetSet{{Reps: 15, WeightKg: 24}}},
		{Name: "Push-up", Circuit: "a", Amrap: true, Sets: []store.TargetSet{{Reps: 12}}}}
	fin := int64(5_000_000)
	if err := st.PutSession(ctx, store.Session{ID: "s1", TemplateID: "x", Name: "X", Plan: plan,
		StartedAt: 1000, FinishedAt: &fin, UpdatedAt: 1}); err != nil {
		t.Fatal(err)
	}
	at := int64(10_000)
	put := func(i, set int) {
		e := plan[i]
		if err := st.PutSet(ctx, store.Set{ID: fmt.Sprint(i, "-", set), SessionID: "s1", ExerciseIndex: i, ExerciseName: e.Name,
			SetIndex: set, TargetReps: e.Sets[0].Reps, Reps: e.Sets[0].Reps, WeightKg: e.Sets[0].WeightKg,
			StartedAt: at, EndedAt: at + 20_000, UpdatedAt: 1}); err != nil {
			t.Fatal(err)
		}
		at += 30_000
	}
	for s := range 3 {
		put(0, s)
	}
	for r := range 8 {
		put(1, r)
		put(2, r)
	}
	var ex []struct {
		Name string            `json:"name"`
		Sets []store.TargetSet `json:"sets"`
	}
	_ = json.Unmarshal(call(t, h, "GET", "/v1/exercises", "").Body.Bytes(), &ex)
	for _, e := range ex {
		if want := map[string]int{"Push-up": 3, "Swing": 1}[e.Name]; len(e.Sets) != want || (e.Name == "Push-up" && e.Sets[0].Reps != 10) {
			t.Errorf("%s: %+v, want %d sets", e.Name, e.Sets, want)
		}
	}
}
