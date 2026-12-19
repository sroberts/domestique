package activity

import "math"

// Durability is how well heart rate held to power over a long, steady ride:
// the aerobic base, read from what was ridden rather than from a test.
type Durability struct {
	// EF is the efficiency factor: normalised power per beat, over the
	// part of the ride analysed. It rises as the same heart rate buys more
	// power.
	EF float64 `json:"ef"`
	// DecouplingPct is how far power per beat fell from the first half of
	// that part to the second (Pw:HR), in percent. Under 5 reads as
	// durable; negative means the second half was the more efficient.
	DecouplingPct float64 `json:"decoupling_pct"`
	// Seconds is the time analysed: after the warm-up, moving, with both
	// power and heart rate.
	Seconds int `json:"seconds"`
}

const (
	// durabilityWarmup is left out at the start, where heart rate is still
	// catching up with power.
	durabilityWarmup = 10 * 60
	// DurabilityMinSeconds is the least time worth reading: shorter, and
	// drift is mostly noise.
	DurabilityMinSeconds = 50 * 60
	// durabilitySteadyVI is the most variable a ride can be (normalised
	// over average power) and still be read. Intervals and surges move
	// heart rate for reasons that aren't durability.
	durabilitySteadyVI = 1.15
	// durabilityMinWatts keeps out rides whose power is mostly zeros, such
	// as a meter that dropped out.
	durabilityMinWatts = 40
)

type durSample struct {
	dt, p, h float64
}

// durabilityOf reads durability from a ride's stream, or nil if the ride is
// too short, too variable, or lacks power or heart rate.
func durabilityOf(s *Stream) *Durability {
	n := s.Len()
	if n == 0 || len(s.Power) != n || len(s.HR) != n || !s.HasPower() || !s.HasHR() {
		return nil
	}
	speed := len(s.Speed) == n
	t0 := s.T[0]
	var xs []durSample
	var total float64
	for i := range s.T {
		if s.T[i]-t0 < durabilityWarmup {
			continue
		}
		p, h := s.Power[i], s.HR[i]
		if p < 0 || p >= 2500 || h < 30 || h > 240 {
			continue
		}
		// Stopped, at lights or a café: neither working nor recovering
		// in a way that says anything about the base.
		if speed && s.Speed[i] < 0.5 && p == 0 {
			continue
		}
		dt := 1.0
		if i+1 < n {
			if d := s.T[i+1] - s.T[i]; d > 0 && d <= 10 {
				dt = float64(d)
			}
		}
		xs = append(xs, durSample{dt, float64(p), float64(h)})
		total += dt
	}
	if total < DurabilityMinSeconds {
		return nil
	}

	// Normalised power over the same samples, for EF and steadiness.
	var sumP, sumH, fourth, fourthN, roll float64
	win := make([]float64, 0, 30)
	for _, x := range xs {
		sumP += x.p * x.dt
		sumH += x.h * x.dt
		win = append(win, x.p)
		roll += x.p
		if len(win) > 30 {
			roll -= win[0]
			win = win[1:]
		}
		if len(win) == 30 {
			r := roll / 30
			fourth += r * r * r * r
			fourthN++
		}
	}
	avgP, avgH := sumP/total, sumH/total
	if avgP < durabilityMinWatts || avgH <= 0 || fourthN == 0 {
		return nil
	}
	np := math.Pow(fourth/fourthN, 0.25)
	if np/avgP > durabilitySteadyVI {
		return nil
	}

	// Power per beat in each half, split by time.
	var t, p1, h1, p2, h2 float64
	for _, x := range xs {
		if t < total/2 {
			p1 += x.p * x.dt
			h1 += x.h * x.dt
		} else {
			p2 += x.p * x.dt
			h2 += x.h * x.dt
		}
		t += x.dt
	}
	if h1 <= 0 || h2 <= 0 || p1 <= 0 {
		return nil
	}
	ef1, ef2 := p1/h1, p2/h2
	return &Durability{
		EF:            math.Round(np/avgH*100) / 100,
		DecouplingPct: math.Round((ef1-ef2)/ef1*1000) / 10,
		Seconds:       int(math.Round(total)),
	}
}
