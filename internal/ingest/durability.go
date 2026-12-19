package ingest

import (
	"context"
	"encoding/json"

	"domestique/internal/activity"
	"domestique/internal/store"
)

// DurabilityRule names the current way durability is read from a ride
// (activity.Durability). BackfillDurability runs once per rule.
const DurabilityRule = "durability-v1"

// BackfillDurability rebuilds rides imported before durability was read, so
// their metrics carry it. Only rides that could have it are rebuilt: power
// for at least the shortest ride read, and heart rate. It returns how many
// it rebuilt.
func (in *Ingester) BackfillDurability(ctx context.Context) (int, error) {
	acts, err := in.Store.ListActivities(ctx, store.ActivityQuery{
		Sports: []string{activity.SportRide, activity.SportVirtualRide}})
	if err != nil {
		return 0, err
	}
	n := 0
	for _, a := range acts {
		var m struct {
			PowerSeconds int             `json:"power_seconds"`
			AvgHR        int             `json:"avg_hr"`
			Durability   json.RawMessage `json:"durability"`
		}
		_ = json.Unmarshal(a.Metrics, &m)
		if m.Durability != nil || m.AvgHR == 0 || m.PowerSeconds < activity.DurabilityMinSeconds {
			continue
		}
		if err := ctx.Err(); err != nil {
			return n, err
		}
		in.mu.Lock()
		err = in.Rebuild(ctx, a.ID)
		in.mu.Unlock()
		if err != nil {
			return n, err
		}
		n++
	}
	return n, nil
}
