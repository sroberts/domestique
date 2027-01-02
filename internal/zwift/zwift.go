// Package zwift is the catalogue of Zwift's cycling routes: how long each is
// and how much it climbs, so a planned ride can point at one.
//
// routes.json is generated from zwift-data (MIT licence, see
// LICENSE.zwift-data) by `make zwift-routes`. Zwift adds routes a few times a
// year; raise ZWIFT_DATA in the Makefile and run it to pick them up. Routes with no climbing recorded there
// are left out.
package zwift

import (
	_ "embed"
	"encoding/json"
	"math"
	"strings"
)

//go:embed routes.json
var routesJSON []byte

// MaxLaps is the most laps of a route one ride can plan.
const MaxLaps = 20

// Route is one cycling route. The lead-in is the road from the start pens to
// the route itself, ridden once however many laps follow.
type Route struct {
	Slug         string  `json:"slug"`
	Name         string  `json:"name"`
	World        string  `json:"world"`
	LapKm        float64 `json:"lap_km"`
	LapClimbM    float64 `json:"lap_climb_m"`
	LeadInKm     float64 `json:"lead_in_km"`
	LeadInClimbM float64 `json:"lead_in_climb_m"`
	Loop         bool    `json:"loop"`       // can be ridden for laps
	EventOnly    bool    `json:"event_only"` // not offered for riding alone
}

// Ride is a route ridden for some laps, lead-in included.
type Ride struct {
	Name       string  `json:"name"`
	World      string  `json:"world"`
	DistanceKm float64 `json:"distance_km"`
	ClimbM     int     `json:"climb_m"`
	EventOnly  bool    `json:"event_only,omitempty"`
}

var (
	routes []Route
	bySlug = map[string]Route{}
)

func init() {
	if err := json.Unmarshal(routesJSON, &routes); err != nil {
		panic("zwift routes.json: " + err.Error()) // built in, so a bad build
	}
	for _, r := range routes {
		bySlug[r.Slug] = r
	}
}

// Routes is every route, by name. Callers must not change it.
func Routes() []Route { return routes }

// Find is the route with this slug.
func Find(slug string) (Route, bool) {
	r, ok := bySlug[slug]
	return r, ok
}

// Title is the route as Zwift writes it: "Tempus Fugit in Watopia".
func (r Route) Title() string { return r.Name + " in " + r.World }

// Ride is the route for laps, with its lead-in.
func (r Route) Ride(laps int) Ride {
	n := float64(max(1, laps))
	return Ride{
		Name: r.Name, World: r.World, EventOnly: r.EventOnly,
		DistanceKm: math.Round((r.LeadInKm+n*r.LapKm)*10) / 10,
		ClimbM:     int(math.Round(r.LeadInClimbM + n*r.LapClimbM)),
	}
}

// plain is text as it is searched: no case, accents or apostrophes, and
// hyphens as spaces. It knows the accents Zwift's names use and their kin.
func plain(s string) string { return folder.Replace(strings.ToLower(s)) }

var folder = strings.NewReplacer(
	"à", "a", "á", "a", "â", "a", "ä", "a", "å", "a", "ç", "c", "è", "e", "é", "e", "ê", "e", "ë", "e",
	"ì", "i", "í", "i", "î", "i", "ï", "i", "ñ", "n", "ò", "o", "ó", "o", "ô", "o", "ö", "o",
	"ù", "u", "ú", "u", "û", "u", "ü", "u", "'", "", "\u2019", "", "-", " ", "\u2013", " ")

// Matches reports whether every word of q is in the route's name or world.
func (r Route) Matches(q string) bool {
	in := plain(r.Name + " " + r.World)
	for _, w := range strings.Fields(plain(q)) {
		if !strings.Contains(in, w) {
			return false
		}
	}
	return true
}

// climbKm is how many flat kilometres 100 m of climbing takes as long as.
const climbKm = 2.5

// EffortKm is a distance with its climbing counted as extra flat kilometres,
// so a flat ride and a hilly one can be compared by speed.
func EffortKm(km, climbM float64) float64 { return km + climbKm*climbM/100 }
