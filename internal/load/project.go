package load

import "time"

// Project runs the fitness model forward: ctl and atl as they stood at the
// end of the day before start, then one day's load per entry. Form on each
// day is, as in Daily, the day before's fitness minus fatigue.
func Project(ctl, atl float64, start time.Time, loads []float64) []Day {
	out := make([]Day, len(loads))
	for i, l := range loads {
		tsb := ctl - atl
		ctl += (l - ctl) / 42
		atl += (l - atl) / 7
		out[i] = Day{Date: start.AddDate(0, 0, i).Format("2006-01-02"), TSS: r1(l), CTL: r1(ctl), ATL: r1(atl), TSB: r1(tsb)}
	}
	return out
}
