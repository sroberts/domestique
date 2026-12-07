package store

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func openTest(t *testing.T) *Store {
	t.Helper()
	s, err := Open(context.Background(), t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.Close() }) // test teardown
	return s
}

// flushed runs FlushCards and returns the events it queued, marking them sent.
func flushed(t *testing.T, s *Store, loc *time.Location) []Outgoing {
	t.Helper()
	ctx := context.Background()
	if err := s.FlushCards(ctx, loc); err != nil {
		t.Fatal(err)
	}
	out, err := s.Unsent(ctx, 100)
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range out {
		if err := s.MarkSent(ctx, o.Seq); err != nil {
			t.Fatal(err)
		}
	}
	return out
}

func card(t *testing.T, o Outgoing) Card {
	t.Helper()
	var c Card
	if err := json.Unmarshal(o.Data, &c); err != nil {
		t.Fatal(err)
	}
	return c
}

func TestCards(t *testing.T) {
	ctx := context.Background()
	s := openTest(t)
	loc, _ := time.LoadLocation("America/New_York")
	y, m, d := time.Now().In(loc).AddDate(0, 0, 2).Date()
	day := time.Date(y, m, d, 0, 0, 0, 0, loc) // midnight, two days on
	date := day.Format(time.DateOnly)
	next := day.AddDate(0, 0, 1).Format(time.DateOnly)

	ride, err := s.PutRidePlan(ctx, RidePlan{Date: date, Name: "Zwift: Jungle Circuit", Kind: "indoor", DurationMin: 60})
	if err != nil {
		t.Fatal(err)
	}
	got := flushed(t, s, loc)
	if len(got) != 1 || got[0].Name != EventCardChanged || got[0].Object != ride.ID {
		t.Fatalf("after planning: %+v", got)
	}
	want := Card{ID: ride.ID, Kind: "ride", Title: "Zwift: Jungle Circuit", Status: CardOpen, Date: date,
		Minutes: 60, Within: "outside", Version: 1}
	if c := card(t, got[0]); c != want {
		t.Fatalf("card %+v, want %+v", c, want)
	}

	// A change a card doesn't carry sends nothing; nor does flushing again.
	if _, err := s.PutRidePlan(ctx, RidePlan{Date: date, Name: "Zwift: Jungle Circuit", Kind: "indoor", DurationMin: 60, TSS: 55, Notes: "spin"}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 0 {
		t.Fatalf("target change sent %+v", got)
	}
	// A new length asks for more time.
	if _, err := s.PutRidePlan(ctx, RidePlan{Date: date, Name: "Zwift: Jungle Circuit", Kind: "indoor", DurationMin: 90}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 1 || card(t, got[0]).Minutes != 90 || card(t, got[0]).Version != 2 {
		t.Fatalf("length change: %+v", got)
	}

	// A move is the same card on another day.
	if _, err := s.MoveRidePlan(ctx, date, next, 0); err != nil {
		t.Fatal(err)
	}
	got = flushed(t, s, loc)
	if len(got) != 1 || card(t, got[0]).Date != next || card(t, got[0]).ID != ride.ID || card(t, got[0]).Version != 3 {
		t.Fatalf("after move: %+v", got)
	}

	// A ride recorded that day does it; a run doesn't.
	start := day.AddDate(0, 0, 1).Add(9 * time.Hour).UnixMilli()
	if err := s.PutActivity(ctx, Activity{ID: "a1", Sport: "run", Name: "Run", StartAt: start, ElapsedS: 1800}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 0 {
		t.Fatalf("a run sent %+v", got)
	}
	if err := s.PutActivity(ctx, Activity{ID: "a2", Sport: "virtual_ride", Name: "Zwift", StartAt: start, ElapsedS: 3600}); err != nil {
		t.Fatal(err)
	}
	got = flushed(t, s, loc)
	if len(got) != 1 || card(t, got[0]).Status != CardDone {
		t.Fatalf("after the ride: %+v", got)
	}

	// Removing the plan deletes its card.
	if err := s.DeleteRidePlan(ctx, next); err != nil {
		t.Fatal(err)
	}
	got = flushed(t, s, loc)
	if len(got) != 1 || got[0].Name != EventCardDeleted || string(got[0].Data) != `{"id":"`+ride.ID+`","version":5}` {
		t.Fatalf("after removing: %+v", got)
	}

	// A strength session: titled by its template, active while logging,
	// renamed with the template.
	if err := s.PutTemplate(ctx, Template{ID: "t1", Name: "Upper", Exercises: []Exercise{{Name: "Press", Sets: []TargetSet{{Reps: 5}}}}}); err != nil {
		t.Fatal(err)
	}
	if err := s.PutPlan(ctx, date, "t1"); err != nil {
		t.Fatal(err)
	}
	lift, _ := s.GetLiftPlan(ctx, date)
	got = flushed(t, s, loc)
	if len(got) != 1 || !strings.HasPrefix(lift.ID, "lift-") || card(t, got[0]) != (Card{ID: lift.ID, Kind: "strength", Title: "Upper", Status: CardOpen, Date: date,
		Minutes: 15, Within: "outside", Version: 1}) {
		t.Fatalf("lift: %+v", got)
	}
	if err := s.PutSession(ctx, Session{ID: "s1", TemplateID: "t1", Name: "Upper", StartedAt: day.Add(18 * time.Hour).UnixMilli()}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 1 || card(t, got[0]).Status != CardActive {
		t.Fatalf("logging: %+v", got)
	}
	if err := s.PutTemplate(ctx, Template{ID: "t1", Name: "Upper body", Exercises: []Exercise{{Name: "Press", Sets: []TargetSet{{Reps: 5}}}}}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 1 || card(t, got[0]).Title != "Upper body" {
		t.Fatalf("renamed: %+v", got)
	}
	// More work in the template asks for more time.
	press := Exercise{Name: "Press", RestSeconds: 180, Sets: []TargetSet{{Reps: 5}, {Reps: 5}, {Reps: 5}, {Reps: 5}, {Reps: 5}}}
	if err := s.PutTemplate(ctx, Template{ID: "t1", Name: "Upper body", Exercises: []Exercise{press, press}}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 1 || card(t, got[0]).Minutes != 40 {
		t.Fatalf("a longer template: %+v", got)
	}

	// Learning the address re-links every card, once.
	for range 2 {
		if err := s.SetBusIdentity(ctx, "scott", "https://domestique.example.ts.net"); err != nil {
			t.Fatal(err)
		}
	}
	got = flushed(t, s, loc)
	if len(got) != 1 || card(t, got[0]).URL != "https://domestique.example.ts.net/" {
		t.Fatalf("relinked: %+v", got)
	}
	if u, _ := s.BusUser(ctx); u != "scott" {
		t.Fatalf("bus user %q", u)
	}

	// Old plans never get a card.
	old := time.Now().In(loc).AddDate(0, 0, -10).Format(time.DateOnly)
	if _, err := s.PutRidePlan(ctx, RidePlan{Date: old, Name: "Old ride", Kind: "outdoor", DurationMin: 60}); err != nil {
		t.Fatal(err)
	}
	if got := flushed(t, s, loc); len(got) != 0 {
		t.Fatalf("old plan sent %+v", got)
	}
}

func TestSessionMinutes(t *testing.T) {
	set := TargetSet{Reps: 5}
	for _, tc := range []struct {
		exs  []Exercise
		want int
	}{
		{nil, minSession},
		{[]Exercise{{Sets: []TargetSet{set, set, set}, RestSeconds: 120}}, 15},                                                            // 495s
		{[]Exercise{{Sets: []TargetSet{set, set, set, set}, RestSeconds: 180}, {Sets: []TargetSet{set, set, set}, RestSeconds: 120}}, 25}, // 900+495
		{[]Exercise{{Sets: make([]TargetSet, 100), RestSeconds: 300}}, maxSession},
	} {
		if got := sessionMinutes(tc.exs); got != tc.want {
			t.Errorf("%+v: %d, want %d", tc.exs, got, tc.want)
		}
	}
}
