package api

import (
	"encoding/json"
	"testing"
	"time"

	"domestique/internal/activity"
	"domestique/internal/store"
)

func TestDurabilityOver(t *testing.T) {
	now := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	ride := func(id string, daysAgo int, ifactor, ef, dec float64, sport string) store.Activity {
		m, _ := json.Marshal(activity.Metrics{Durability: &activity.Durability{EF: ef, DecouplingPct: dec, Seconds: 4000}})
		return store.Activity{ID: id, Sport: sport, StartAt: now.AddDate(0, 0, -daysAgo).UnixMilli(), Intensity: ifactor, Metrics: m}
	}
	noDur, _ := json.Marshal(activity.Metrics{})
	acts := []store.Activity{
		ride("r1", 3, 0.70, 1.60, 3.0, activity.SportRide),
		ride("r2", 10, 0.65, 1.70, 2.0, activity.SportVirtualRide),
		ride("r3", 20, 0, 1.50, 4.0, activity.SportRide), // no FTP: counted on steadiness
		ride("b1", 40, 0.72, 1.40, 8.0, activity.SportRide),
		ride("b2", 60, 0.68, 1.44, 6.0, activity.SportRide),
		ride("hard", 5, 0.92, 1.90, 1.0, activity.SportRide),   // too hard to compare
		ride("old", 100, 0.70, 1.20, 12.0, activity.SportRide), // outside 12 weeks
		{ID: "none", Sport: activity.SportRide, StartAt: now.AddDate(0, 0, -2).UnixMilli(), Metrics: noDur},
	}
	got := durabilityOver(acts, now)
	if len(got.Rides) != 5 || got.Rides[0].ActivityID != "b2" || got.Rides[4].ActivityID != "r1" {
		t.Fatalf("rides = %+v", got.Rides)
	}
	if got.Recent.Rides != 3 || *got.Recent.EF != 1.6 || *got.Recent.DecouplingPct != 3 {
		t.Errorf("last 4 weeks = %+v", got.Recent)
	}
	if got.Before.Rides != 2 || *got.Before.EF != 1.42 || *got.Before.DecouplingPct != 7 {
		t.Errorf("weeks 5 to 12 = %+v", got.Before)
	}

	empty := durabilityOver(nil, now)
	if empty.Rides == nil || empty.Recent.Rides != 0 || empty.Recent.EF != nil {
		t.Errorf("no rides = %+v", empty)
	}
}
