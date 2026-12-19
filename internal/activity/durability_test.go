package activity

import (
	"math"
	"testing"
)

// ride makes a 1 Hz stream of secs seconds with power and heart rate from
// the given functions of the second.
func ride(secs int, power, hr func(int) int32) *Stream {
	s := &Stream{}
	for i := 0; i < secs; i++ {
		s.T = append(s.T, int32(i))
		s.Power = append(s.Power, power(i))
		s.HR = append(s.HR, hr(i))
	}
	return s
}

func steady(w int32) func(int) int32 { return func(int) int32 { return w } }

func TestDurability_SteadyRideHoldsLevel(t *testing.T) {
	d := durabilityOf(ride(2*3600, steady(200), steady(140)))
	if d == nil {
		t.Fatal("no durability for a steady two-hour ride")
	}
	if d.DecouplingPct != 0 {
		t.Errorf("decoupling = %v, want 0", d.DecouplingPct)
	}
	if d.EF != 1.43 { // 200 W / 140 bpm
		t.Errorf("EF = %v, want 1.43", d.EF)
	}
	if d.Seconds != 2*3600-durabilityWarmup {
		t.Errorf("seconds = %d, want the ride less the warm-up", d.Seconds)
	}
}

func TestDurability_HeartRateDriftShows(t *testing.T) {
	secs := 2*3600 + durabilityWarmup
	// Same power throughout; heart rate 140 for the first half of what's
	// read and 150 for the second.
	mid := durabilityWarmup + (secs-durabilityWarmup)/2
	hr := func(i int) int32 {
		if i < mid {
			return 140
		}
		return 150
	}
	d := durabilityOf(ride(secs, steady(200), hr))
	if d == nil {
		t.Fatal("no durability")
	}
	want := math.Round((1-140.0/150)*1000) / 10 // 6.7
	if d.DecouplingPct != want {
		t.Errorf("decoupling = %v, want %v", d.DecouplingPct, want)
	}
}

func TestDurability_WarmUpIsLeftOut(t *testing.T) {
	// A high heart rate in the first ten minutes only must not read as a
	// second half that got easier.
	hr := func(i int) int32 {
		if i < durabilityWarmup {
			return 175
		}
		return 140
	}
	if d := durabilityOf(ride(2*3600, steady(200), hr)); d == nil || d.DecouplingPct != 0 {
		t.Errorf("warm-up counted: %+v", d)
	}
}

func TestDurability_NotRead(t *testing.T) {
	intervals := func(i int) int32 {
		if (i/60)%2 == 0 {
			return 350
		}
		return 60
	}
	withPause := ride(2*3600, steady(200), steady(140))
	withPause.HR = nil
	for name, s := range map[string]*Stream{
		"too short":       ride(durabilityWarmup+DurabilityMinSeconds-60, steady(200), steady(140)),
		"intervals":       ride(2*3600, intervals, steady(150)),
		"no heart rate":   withPause,
		"power all zeros": ride(2*3600, steady(0), steady(120)),
		"empty":           {},
	} {
		if d := durabilityOf(s); d != nil {
			t.Errorf("%s: read as %+v", name, d)
		}
	}
}

func TestDurability_StopsAreLeftOut(t *testing.T) {
	s := ride(2*3600, steady(200), steady(140))
	s.Speed = make([]float32, s.Len())
	for i := range s.Speed {
		s.Speed[i] = 8
	}
	// Twenty minutes stopped in the second half, heart rate falling: not
	// riding, so it can't make the second half look less efficient.
	for i := 5000; i < 6200; i++ {
		s.Speed[i], s.Power[i], s.HR[i] = 0, 0, 90
	}
	d := durabilityOf(s)
	if d == nil || d.DecouplingPct != 0 {
		t.Errorf("stop counted: %+v", d)
	}
	if d != nil && d.Seconds != 2*3600-durabilityWarmup-1200 {
		t.Errorf("seconds = %d", d.Seconds)
	}
}

func TestCompute_CarriesDurability(t *testing.T) {
	if m := Compute(ride(2*3600, steady(200), steady(140))); m.Durability == nil {
		t.Error("Compute left durability out")
	}
}
