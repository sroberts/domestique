package zwift

import "testing"

func TestRoutesAreUsable(t *testing.T) {
	if len(Routes()) < 300 || len(bySlug) != len(Routes()) {
		t.Fatalf("%d routes, %d slugs", len(Routes()), len(bySlug))
	}
	for _, r := range Routes() {
		// A plan takes the title as its name, at most 80 characters.
		if r.Slug == "" || r.Name == "" || r.World == "" || r.LapKm <= 0 || r.LapClimbM <= 0 || r.LeadInKm < 0 || len(r.Title()) > 80 {
			t.Errorf("bad route %+v", r)
		}
	}
}

func TestRideCountsTheLeadInOnce(t *testing.T) {
	r := Route{LapKm: 7.862, LapClimbM: 83, LeadInKm: 5.937, LeadInClimbM: 17}
	if g := r.Ride(3); g.DistanceKm != 29.5 || g.ClimbM != 266 {
		t.Fatalf("3 laps: %+v", g)
	}
	if r.Ride(0) != r.Ride(1) {
		t.Fatal("no laps isn't one lap")
	}
}
