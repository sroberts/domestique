package api

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"testing"
	"time"

	"domestique/internal/band"
	"domestique/internal/ingest"
)

// bandRecord is a made-up 4.0 history record: one second at hr bpm.
func bandRecord(g band.Gen, unix int64, hr byte) []byte {
	in := make([]byte, 96)
	in[0], in[1], in[2] = band.TypeHistorical, 24, 0x05
	binary.LittleEndian.PutUint32(in[7:], uint32(unix))
	in[17] = hr
	return band.Build(g, in)
}

func TestPostBandFrames(t *testing.T) {
	a, h := newTestAPI(t)
	a.Ingest = &ingest.Ingester{Store: a.Store, StorageDir: t.TempDir(), Log: a.Log, Loc: time.UTC}
	ctx := context.Background()
	start := time.Now().Add(-time.Hour).Truncate(time.Second)

	var frames [][]byte
	for i := range 60 {
		frames = append(frames, bandRecord(band.Gen4, start.Unix()+int64(i), byte(100+i%20)))
	}
	frames = append(frames,
		bandRecord(band.Gen4, start.Unix()+60, 0), // off the wrist
		bandRecord(band.Gen4, 1_000, 70),          // clock never set
		band.Build(band.Gen4, []byte{band.TypeEvent, 1, band.EventWristOff, 0, 0, 0, 0, 0}),
	)
	bad := bandRecord(band.Gen4, start.Unix()+61, 90)
	bad[30] ^= 0xFF
	frames = append(frames, bad)

	body := map[string]any{"gen": 4, "device": "test-band", "frames": frames}
	w := do(t, h, "POST", "/v1/band/frames", body)
	if w.Code != 200 {
		t.Fatalf("post = %d %s", w.Code, w.Body)
	}
	var res map[string]int
	if err := json.Unmarshal(w.Body.Bytes(), &res); err != nil {
		t.Fatal(err)
	}
	want := map[string]int{"frames": 63, "bad": 1, "samples": 62, "hr": 60, "clockless": 1, "undecoded": 0}
	for k, v := range want {
		if res[k] != v {
			t.Errorf("%s = %d, want %d (%v)", k, res[k], v, res)
		}
	}
	hr, err := a.Store.HR(ctx, start.UnixMilli(), start.Add(2*time.Minute).UnixMilli())
	if err != nil {
		t.Fatal(err)
	}
	if len(hr) != 60 || hr[0].BPM != 100 || hr[0].T != start.UnixMilli() {
		t.Fatalf("hr = %d samples, first %+v", len(hr), hr[0])
	}

	// The same upload again (the phone retrying) changes nothing.
	if w := do(t, h, "POST", "/v1/band/frames", body); w.Code != 200 {
		t.Fatalf("retry = %d", w.Code)
	}
	if again, _ := a.Store.HR(ctx, start.UnixMilli(), start.Add(2*time.Minute).UnixMilli()); len(again) != 60 {
		t.Errorf("retry duplicated heart rate: %d", len(again))
	}

	// 5.0 history is kept but not read yet.
	w = do(t, h, "POST", "/v1/band/frames", map[string]any{"gen": 5, "frames": [][]byte{bandRecord(band.Gen5, start.Unix()+90, 80)}})
	if w.Code != 200 {
		t.Fatalf("gen5 = %d %s", w.Code, w.Body)
	}
	_ = json.Unmarshal(w.Body.Bytes(), &res)
	if res["undecoded"] != 1 || res["hr"] != 0 {
		t.Errorf("gen5 = %v", res)
	}
}

func TestPostBandFramesRejects(t *testing.T) {
	_, h := newTestAPI(t)
	for name, body := range map[string]any{
		"gen":       map[string]any{"gen": 3, "frames": [][]byte{{1}}},
		"no frames": map[string]any{"gen": 4},
		"device":    map[string]any{"gen": 4, "device": string(make([]byte, 129)), "frames": [][]byte{{1}}},
	} {
		if w := do(t, h, "POST", "/v1/band/frames", body); w.Code != 400 {
			t.Errorf("%s = %d", name, w.Code)
		}
	}
	if w := do(t, h, "POST", "/v1/band/frames", "not an object"); w.Code != 400 {
		t.Errorf("bad JSON = %d", w.Code)
	}
	// Nothing is read before it can be kept.
	if w := do(t, h, "POST", "/v1/band/frames", map[string]any{"gen": 4, "frames": [][]byte{{1}}}); w.Code != 503 {
		t.Errorf("no storage = %d", w.Code)
	}
}
