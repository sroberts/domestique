package api

import (
	"math/rand/v2"
	"slices"
	"testing"
)

// Lifts tied on sessions must come back in one order however the map that
// built them was walked: most sessions, then the latest session, lifts from
// one session in the order they were lifted, then name.
func TestSortLiftsIsStable(t *testing.T) {
	// Session at 100: squat, bench, row, lifted in that order. Session at 300:
	// curl. Back squat was trained three times. Two lifts share every time.
	want := []string{"Back squat", "Curl", "Squat", "Bench", "Row", "Deadlift", "overhead press"}
	base := []liftPR{
		{Exercise: "Row", Sessions: 1, LatestAt: 130, sessionAt: 100},
		{Exercise: "Deadlift", Sessions: 1, LatestAt: 50, sessionAt: 50},
		{Exercise: "Back squat", Sessions: 3, LatestAt: 10, sessionAt: 10},
		{Exercise: "overhead press", Sessions: 1, LatestAt: 50, sessionAt: 50},
		{Exercise: "Bench", Sessions: 1, LatestAt: 120, sessionAt: 100},
		{Exercise: "Curl", Sessions: 1, LatestAt: 300, sessionAt: 300},
		{Exercise: "Squat", Sessions: 1, LatestAt: 100, sessionAt: 100},
	}
	for range 50 {
		prs := slices.Clone(base)
		rand.Shuffle(len(prs), func(i, j int) { prs[i], prs[j] = prs[j], prs[i] })
		sortLifts(prs)
		got := make([]string, len(prs))
		for i, p := range prs {
			got[i] = p.Exercise
		}
		if !slices.Equal(got, want) {
			t.Fatalf("order %v, want %v", got, want)
		}
	}
}
