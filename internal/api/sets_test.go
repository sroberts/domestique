package api

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"domestique/internal/store"
)

// A set's place in its session is bounded: plans grow to fit their sets,
// so an unbounded index would let one request allocate without limit.
func TestPutSetIndexBounds(t *testing.T) {
	_, _, h := testAPI(t)
	at := time.Now().UnixMilli()
	set := func(id string, ex, idx int) store.Set {
		return store.Set{ID: id, SessionID: "s1", ExerciseIndex: ex, ExerciseName: "Push-up", SetIndex: idx,
			TargetReps: 10, Reps: 10, StartedAt: at, EndedAt: at + 30_000, UpdatedAt: at + 30_000}
	}
	for _, c := range []struct {
		name    string
		ex, idx int
		ok      bool
	}{
		{"first", 0, 0, true},
		{"last allowed", store.MaxExerciseIndex, store.MaxSetIndex, true},
		{"set past the end", 0, store.MaxSetIndex + 1, false},
		{"huge set index", 0, 1 << 30, false},
		{"negative set index", 0, -1, false},
		{"exercise past the end", store.MaxExerciseIndex + 1, 0, false},
		{"negative exercise index", -1, 0, false},
	} {
		w := do(t, h, "PUT", "/v1/sets/"+strings.ReplaceAll(c.name, " ", "-"), set(strings.ReplaceAll(c.name, " ", "-"), c.ex, c.idx))
		if c.ok && w.Code != http.StatusOK {
			t.Errorf("%s: %d %s, want 200", c.name, w.Code, w.Body)
		}
		if !c.ok && (w.Code != http.StatusBadRequest || !strings.Contains(w.Body.String(), "set_index must be 0-99")) {
			t.Errorf("%s: %d %s, want 400", c.name, w.Code, w.Body)
		}
	}
}

// A late set for a merged session goes after the last one placed; past the
// bound there is no room for it, and the plan doesn't grow.
func TestMergeLateSetFull(t *testing.T) {
	a, h := mergeAPI(t)
	ctx := context.Background()
	upload(t, h, "first", "circuit", morning, 1)
	upload(t, h, "second", "circuit", morning.Add(10*time.Minute), 1)
	if w := do(t, h, "POST", "/v1/sessions/first/merge", map[string]string{"with": "second"}); w.Code != 200 {
		t.Fatalf("merge: %d %s", w.Code, w.Body)
	}
	at := morning.Add(20 * time.Minute).UnixMilli()
	full := store.Set{ID: "first-full", SessionID: "first", ExerciseIndex: 1, ExerciseName: "Push-up", SetIndex: store.MaxSetIndex,
		TargetReps: 12, Reps: 12, StartedAt: at, EndedAt: at + 30_000, UpdatedAt: at + 30_000}
	if err := a.Store.PutSet(ctx, full); err != nil {
		t.Fatal(err)
	}
	before, _ := a.Store.GetSession(ctx, "first")
	late := full
	late.ID, late.SessionID, late.SetIndex = "second-late", "second", 2
	if w := do(t, h, "PUT", "/v1/sets/"+late.ID, late); w.Code != http.StatusConflict {
		t.Fatalf("late set past the bound: %d %s, want 409", w.Code, w.Body)
	}
	after, _ := a.Store.GetSession(ctx, "first")
	if len(after.Plan[1].Sets) != len(before.Plan[1].Sets) {
		t.Fatalf("plan grew from %d to %d push-up sets", len(before.Plan[1].Sets), len(after.Plan[1].Sets))
	}
}
