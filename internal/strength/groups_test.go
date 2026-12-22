package strength

import (
	"testing"

	"domestique/internal/store"
)

func TestSeedGroup(t *testing.T) {
	for name, want := range map[string]string{
		"Back squat":            GroupLegs,
		"Bulgarian split squat": GroupLegs,
		"Goblet Squat":          GroupLegs,
		"Leg press":             GroupLegs,
		"Walking lunges":        GroupLegs,
		"Calf raise":            GroupLegs,
		"Romanian deadlift":     GroupPosterior,
		"Trap bar deadlift":     GroupPosterior,
		"DB RDL":                GroupPosterior,
		"RDLs":                  GroupPosterior,
		"Seated leg curl":       GroupPosterior,
		"Hip thrust":            GroupPosterior,
		"Kettlebell swing":      GroupPosterior,
		"Bench press":           GroupPush,
		"Overhead Press":        GroupPush,
		"Push-ups":              GroupPush,
		"Dips":                  GroupPush,
		"Push press":            GroupPush,
		"Pull-up":               GroupPull,
		"Bent-over row":         GroupPull,
		"Lat pulldown":          GroupPull,
		"Hammer curl":           GroupPull,
		"Face pull":             GroupPull,
		"Plank":                 GroupCore,
		"Pallof press":          GroupCore,
		"Hanging leg raise":     GroupCore,
		"Farmer's carry":        GroupCore,
		"Ab wheel rollout":      GroupCore,
		"Hurdle hops":           "", // not "rdl"
		"Throwdown":             "", // not "row"
		"Turkish get-up":        "",
	} {
		if got := SeedGroup(name); got != want {
			t.Errorf("SeedGroup(%q) = %q, want %q", name, got, want)
		}
	}
}

func TestGrouper(t *testing.T) {
	g := Grouper{
		Canon: store.Canon{"bb bench": "Bench press", "zercher": "Zercher squat"},
		Set:   map[string]string{"zercher squat": GroupPosterior, "turkish get-up": GroupCore, "plank": GroupNone},
	}
	for name, want := range map[string]string{
		"BB bench":       GroupPush,      // the alias's seed
		"zercher":        GroupPosterior, // the choice for the name it counts as
		"Turkish get-up": GroupCore,      // a choice for a name with no seed
		"Plank":          "",             // chosen as none, over its seed
		"Back squat":     GroupLegs,
	} {
		if got := g.Of(name); got != want {
			t.Errorf("Of(%q) = %q, want %q", name, got, want)
		}
	}

	set := func(name string, secs int64) store.Set {
		return store.Set{ExerciseName: name, Reps: 5, WeightKg: 100, StartedAt: 0, EndedAt: secs * 1000}
	}
	by := g.SetsByGroup([]store.Set{set("Back squat", 60), set("Back squat", 60), set("Back squat", 1), set("RDL", 60), set("BB bench", 60), set("Turkish get-up", 60), set("Mystery", 60)})
	if by[GroupLegs] != 2 || by[GroupPosterior] != 1 || by[GroupPush] != 1 || by[GroupCore] != 1 || len(by) != 4 || LowerSets(by) != 3 {
		t.Errorf("sets by group %v: a tapped set and an ungrouped lift don't count", by)
	}
	tpl := store.Template{Exercises: []store.Exercise{
		{Name: "Back squat", Sets: make([]store.TargetSet, 4)},
		{Name: "Leg curl", Sets: make([]store.TargetSet, 3)},
		{Name: "Plank", Sets: make([]store.TargetSet, 3)},
	}}
	if p := g.PlannedByGroup(tpl); LowerSets(p) != 7 || p[GroupCore] != 0 {
		t.Errorf("planned %v", p)
	}
	if !ValidGroup("legs") || ValidGroup("arms") || ValidGroup(GroupNone) || !Lower(GroupPosterior) || Lower(GroupPush) {
		t.Error("ValidGroup or Lower")
	}
}

func TestAChosenGroupFindsANameWithExtraSpaces(t *testing.T) {
	g := Grouper{Set: map[string]string{GroupKey("Back  Squat "): "push"}}
	if got := g.Of("back squat"); got != "push" {
		t.Fatalf("Of(back squat) = %q, want push", got)
	}
	if got := g.Of(" Back  Squat"); got != "push" {
		t.Fatalf("Of with extra spaces = %q, want push", got)
	}
}
