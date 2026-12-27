package strength

import (
	"strings"

	"domestique/internal/store"
)

// Muscle groups say what a lift loads, so a heavy squat day and a threshold
// ride stop being two numbers in one load total. Each exercise has one
// primary group: seeded here from its name for the common lifts, and set by
// the athlete for the rest, or to correct a seed.

// Group keys, in the order they're shown.
const (
	GroupLegs      = "legs"
	GroupPosterior = "posterior"
	GroupPush      = "push"
	GroupPull      = "pull"
	GroupCore      = "core"
)

// Groups lists the group keys with their labels, in order.
var Groups = []struct {
	Key   string `json:"key"`
	Label string `json:"label"`
}{
	{GroupLegs, "Legs"},
	{GroupPosterior, "Posterior chain"},
	{GroupPush, "Push"},
	{GroupPull, "Pull"},
	{GroupCore, "Core"},
}

// ValidGroup reports whether g is a group key.
func ValidGroup(g string) bool {
	for _, x := range Groups {
		if x.Key == g {
			return true
		}
	}
	return false
}

// Lower reports whether a group loads the legs: the lifts that get in the
// way of a hard ride.
func Lower(g string) bool { return g == GroupLegs || g == GroupPosterior }

// seeds match an exercise name's words, first match wins, so the more
// particular names come first: "leg curl" before "curl", "split squat"
// before "squat", "push press" before "press".
var seeds = []struct{ words, group string }{
	{"pallof", GroupCore}, // a press that loads the core
	{"leg curl", GroupPosterior},
	{"hamstring curl", GroupPosterior},
	{"nordic", GroupPosterior},
	{"leg extension", GroupLegs},
	{"leg press", GroupLegs},
	{"hip thrust", GroupPosterior},
	{"glute bridge", GroupPosterior},
	{"good morning", GroupPosterior},
	{"romanian", GroupPosterior},
	{"rdl", GroupPosterior},
	{"deadlift", GroupPosterior},
	{"kettlebell swing", GroupPosterior},
	{"kb swing", GroupPosterior},
	{"swing", GroupPosterior},
	{"back extension", GroupPosterior},
	{"hyperextension", GroupPosterior},
	{"calf", GroupLegs},
	{"split squat", GroupLegs},
	{"squat", GroupLegs},
	{"lunge", GroupLegs},
	{"step up", GroupLegs},
	{"step-up", GroupLegs},
	{"pistol", GroupLegs},
	{"wall sit", GroupLegs},
	{"push press", GroupPush},
	{"push-up", GroupPush},
	{"push up", GroupPush},
	{"pushup", GroupPush},
	{"bench", GroupPush},
	{"overhead press", GroupPush},
	{"shoulder press", GroupPush},
	{"military press", GroupPush},
	{"chest press", GroupPush},
	{"press", GroupPush},
	{"dip", GroupPush},
	{"fly", GroupPush},
	{"flye", GroupPush},
	{"tricep", GroupPush},
	{"lateral raise", GroupPush},
	{"pull-up", GroupPull},
	{"pull up", GroupPull},
	{"pullup", GroupPull},
	{"chin-up", GroupPull},
	{"chin up", GroupPull},
	{"chinup", GroupPull},
	{"pulldown", GroupPull},
	{"pull-down", GroupPull},
	{"row", GroupPull},
	{"face pull", GroupPull},
	{"curl", GroupPull},
	{"shrug", GroupPull},
	{"plank", GroupCore},
	{"crunch", GroupCore},
	{"sit-up", GroupCore},
	{"situp", GroupCore},
	{"dead bug", GroupCore},
	{"hollow", GroupCore},
	{"leg raise", GroupCore},
	{"ab ", GroupCore},
	{"rollout", GroupCore},
	{"russian twist", GroupCore},
	{"bird dog", GroupCore},
	{"carry", GroupCore},
}

// SeedGroup is the group an exercise's name suggests, or "" when it
// suggests none.
func SeedGroup(name string) string {
	n := " " + strings.ToLower(strings.Join(strings.Fields(name), " ")) + " "
	for _, s := range seeds {
		w := s.words
		// Short words match whole words only: "rdl", "dip" and "row"
		// mustn't match inside "hurdle", "dipstick" or "throw".
		if len(strings.TrimSpace(w)) <= 4 {
			if strings.Contains(n, " "+strings.TrimSpace(w)+" ") || strings.Contains(n, " "+strings.TrimSpace(w)+"s ") {
				return s.group
			}
			continue
		}
		if strings.Contains(n, w) {
			return s.group
		}
	}
	return ""
}

// GroupNone is the stored choice for an exercise the athlete says has no
// group, so its seed doesn't come back.
const GroupNone = "none"

// Grouper finds each exercise's group: the athlete's choice for the name it
// counts as, then for the name itself, then the seeds.
type Grouper struct {
	Canon store.Canon
	Set   map[string]string // lower-case name → group key or GroupNone
}

// GroupKey is the key a name's chosen group is kept under: lower case, with
// runs of spaces as one, as the exercise-groups routes store it.
func GroupKey(name string) string { return strings.ToLower(strings.Join(strings.Fields(name), " ")) }

// Of is name's group, or "" for none.
func (g Grouper) Of(name string) string {
	c := g.Canon.Of(name)
	for _, n := range []string{c, name} {
		if v, ok := g.Set[GroupKey(n)]; ok {
			if v == GroupNone {
				return ""
			}
			return v
		}
	}
	if s := SeedGroup(c); s != "" {
		return s
	}
	return SeedGroup(name)
}

// SetsByGroup counts working sets by group: sets that count (not tapped
// through) of exercises with a group.
func (g Grouper) SetsByGroup(sets []store.Set) map[string]int {
	out := map[string]int{}
	for _, s := range Counted(sets) {
		if k := g.Of(s.ExerciseName); k != "" {
			out[k]++
		}
	}
	return out
}

// PlannedByGroup counts a template's planned sets by group.
func (g Grouper) PlannedByGroup(t store.Template) map[string]int {
	out := map[string]int{}
	for _, e := range t.Exercises {
		if k := g.Of(e.Name); k != "" {
			out[k] += len(e.Sets)
		}
	}
	return out
}

// HeavyLowerSets is how many working sets of legs and posterior chain make
// a session a leg day: enough to blunt a hard ride within about a day and a
// half either side.
const HeavyLowerSets = 6

// LowerSets is how many of the counts are of the legs.
func LowerSets(by map[string]int) int { return by[GroupLegs] + by[GroupPosterior] }
