package api

import (
	"encoding/json"
	"io"
	"net/http"
	"strconv"
	"time"

	"domestique/internal/band"
	"domestique/internal/store"
)

// bandSource names heart rate read straight from the Whoop band.
const bandSource = "band"

// earliestBandClock rejects records stamped before the band's clock was set:
// a band whose battery died counts up from 1970.
var earliestBandClock = time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC).Unix()

func (a *API) registerBand(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/band/frames", a.postBandFrames)
}

// postBandFrames takes frames the iPhone app drained from the band, one
// complete frame (envelope and checksums) per entry. The upload is kept as a
// raw file before anything is read from it, so a 200 means the phone may
// let its copy go. See docs/band.md.
func (a *API) postBandFrames(w http.ResponseWriter, r *http.Request) {
	// Same rule as readJSON: a body that doesn't say it is JSON is refused
	// before anything is kept, so a cross-site form can't post frames.
	if !isJSON(r.Header.Get("Content-Type")) {
		writeErr(w, http.StatusUnsupportedMediaType, "send the body as JSON, with Content-Type: application/json")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 16<<20)
	raw, err := io.ReadAll(r.Body)
	if err != nil {
		writeErr(w, http.StatusRequestEntityTooLarge, "upload too large: send at most 16 MB at a time")
		return
	}
	var body struct {
		Gen    int      `json:"gen"`
		Device string   `json:"device"`
		Frames [][]byte `json:"frames"` // base64
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON: "+err.Error())
		return
	}
	g := band.Gen(body.Gen)
	switch {
	case !g.Valid():
		writeErr(w, http.StatusBadRequest, "gen must be 4 or 5")
		return
	case len(body.Device) > 128:
		writeErr(w, http.StatusBadRequest, "device is at most 128 characters")
		return
	case len(body.Frames) == 0:
		writeErr(w, http.StatusBadRequest, "no frames")
		return
	}
	if a.Ingest == nil {
		writeErr(w, http.StatusServiceUnavailable, "storage is not ready")
		return
	}
	if err := a.Ingest.KeepRawJSON(r.Context(), raw, "band:gen"+strconv.Itoa(body.Gen)); err != nil {
		a.fail(w, r, err)
		return
	}

	var res struct {
		Frames    int `json:"frames"`    // passed their checksums
		Bad       int `json:"bad"`       // failed them (kept in the raw file)
		Samples   int `json:"samples"`   // 1 Hz records decoded
		HR        int `json:"hr"`        // of those, with a heart rate
		Clockless int `json:"clockless"` // stamped before the clock was set
		Undecoded int `json:"undecoded"` // history records of a layout not read yet
	}
	latest := time.Now().Add(time.Hour).Unix()
	var hr []store.HRSample
	var lo, hi int64
	for _, b := range body.Frames {
		f, err := band.Parse(g, b)
		if err != nil {
			res.Bad++
			continue
		}
		res.Frames++
		if f.Type() != band.TypeHistorical {
			continue
		}
		s, ok := band.Sample{}, false
		if g == band.Gen4 {
			s, ok = band.DecodeSample(f)
		}
		if !ok {
			res.Undecoded++
			continue
		}
		res.Samples++
		if s.Unix < earliestBandClock || s.Unix > latest {
			res.Clockless++
			continue
		}
		if s.HR < 25 || s.HR > 240 {
			continue
		}
		ms := s.Unix * 1000
		hr = append(hr, store.HRSample{T: ms, BPM: s.HR})
		if lo == 0 || ms < lo {
			lo = ms
		}
		hi = max(hi, ms)
	}
	res.HR = len(hr)
	if err := a.Store.PutHR(r.Context(), bandSource, hr); err != nil {
		a.fail(w, r, err)
		return
	}
	a.refreshHR(r.Context(), lo, hi)
	writeJSON(w, http.StatusOK, res)
}
