package ingest_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"domestique/internal/activity"
)

// A long steady ride imported before durability was read gets it on
// backfill, once; a ride too short to read is left alone.
func TestDurabilityBackfill(t *testing.T) {
	in, st, _ := setup(t)
	ctx := context.Background()
	start := time.Date(2026, 10, 2, 7, 0, 0, 0, time.UTC)

	stream := func(secs int) activity.Stream {
		var s activity.Stream
		for i := 0; i < secs; i++ {
			s.T = append(s.T, int32(i))
			s.Power = append(s.Power, 190)
			s.HR = append(s.HR, 135)
		}
		return s
	}
	for _, r := range []struct {
		act, src string
		secs     int
		at       time.Time
	}{
		{"a_long", "wahoo:1", 2 * 3600, start},
		{"a_short", "wahoo:2", 40 * 60, start.Add(48 * time.Hour)},
	} {
		putRecording(t, st, r.act, r.src, "wahoo", "ride", r.at, r.secs/60, nil)
		if err := st.PutStream(ctx, r.src, stream(r.secs)); err != nil {
			t.Fatal(err)
		}
		// Metrics as an import before durability left them.
		m := activity.Compute(&activity.Stream{})
		m.PowerSeconds, m.AvgHR = r.secs, 135
		raw, _ := json.Marshal(m)
		a, _ := st.GetActivity(ctx, r.act)
		a.Metrics = raw
		if err := st.PutActivity(ctx, a); err != nil {
			t.Fatal(err)
		}
	}

	n, err := in.BackfillDurability(ctx)
	if err != nil || n != 1 {
		t.Fatalf("backfill: n=%d err=%v, want the long ride only", n, err)
	}
	a, _ := st.GetActivity(ctx, "a_long")
	var m activity.Metrics
	if err := json.Unmarshal(a.Metrics, &m); err != nil || m.Durability == nil || m.Durability.EF != 1.41 {
		t.Fatalf("long ride after backfill: %+v (%v)", m.Durability, err)
	}
	if n, _ := in.BackfillDurability(ctx); n != 0 {
		t.Fatalf("second backfill rebuilt %d", n)
	}
}
