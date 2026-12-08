package api

import (
	"math/rand/v2"
	"slices"
	"testing"
)

// Lifts tied on sessions must come back in one order however the map that
// built them was walked: most sessions, then most recent, then name.
func TestSortLiftsIsStable(t *testing.T) {
	want := []string{"Back squat", "Curl", "Bent-over row", "Deadlift", "overhead press"}
	base := []liftPR{
		{Exercise: "Deadlift", Sessions: 1, LatestAt: 100},
		{Exercise: "Back squat", Sessions: 3, LatestAt: 50},
		{Exercise: "overhead press", Sessions: 1, LatestAt: 100},
		{Exercise: "Curl", Sessions: 1, LatestAt: 300},
		{Exercise: "Bent-over row", Sessions: 1, LatestAt: 200},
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
