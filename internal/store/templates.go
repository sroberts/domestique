package store

import (
	"context"
	"errors"
	"fmt"
	"math"
	"regexp"
	"strings"
)

// Limits on a template, shared by REST, MCP and the seed files.
const (
	MaxTemplateName = 80
	MaxExercises    = 30
	MaxSetsPerLift  = 20
	// MaxSetIndex and MaxExerciseIndex bound a logged set's place in its
	// session. Plans grow to fit the sets on them, so an unbounded index
	// would let one request make the server allocate without limit. A
	// session can run past a template's sets (rounds added in the session,
	// sessions merged), so these sit well above MaxSetsPerLift and
	// MaxExercises.
	MaxSetIndex      = 99
	MaxExerciseIndex = 99
	MaxNotes         = 500
	MaxRestSeconds   = 900
	// MinCapSeconds and MaxCapSeconds bound an AMRAP circuit's time cap.
	MinCapSeconds = 60
	MaxCapSeconds = 3600
	MaxReps       = 100
	MaxWeightKg   = 1000
	WeightStepKg  = 0.25
)

var (
	templateIDRe = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)
	circuitRe    = regexp.MustCompile(`^[A-Za-z0-9_-]{1,16}$`)
)

// ValidationError is a template the store refuses, with a message fit to
// show the athlete (or Claude) as is.
type ValidationError struct{ Msg string }

func (e *ValidationError) Error() string { return e.Msg }

func invalid(format string, a ...any) error { return &ValidationError{fmt.Sprintf(format, a...)} }

// CleanTemplate trims names and notes, drops prescription notes (Change is
// computed per day, never stored), and checks every limit. Every writer of
// templates goes through it.
func CleanTemplate(t Template) (Template, error) {
	t.Name = strings.TrimSpace(t.Name)
	switch {
	case !templateIDRe.MatchString(t.ID):
		return t, invalid("id must be 1-64 letters, digits, dashes or underscores")
	case t.Name == "":
		return t, invalid("name is required")
	case len([]rune(t.Name)) > MaxTemplateName:
		return t, invalid("name must be at most %d characters", MaxTemplateName)
	case len(t.Exercises) == 0:
		return t, invalid("a workout needs at least one exercise")
	case len(t.Exercises) > MaxExercises:
		return t, invalid("a workout can have at most %d exercises", MaxExercises)
	}
	ex := make([]Exercise, len(t.Exercises))
	for i, e := range t.Exercises {
		e.Name = strings.TrimSpace(e.Name)
		e.Notes = strings.TrimSpace(e.Notes)
		e.Circuit = strings.TrimSpace(e.Circuit)
		e.Change = ""
		n := i + 1
		switch {
		case e.Name == "":
			return t, invalid("exercise %d needs a name", n)
		case len([]rune(e.Name)) > MaxTemplateName:
			return t, invalid("exercise %d: name must be at most %d characters", n, MaxTemplateName)
		case len(e.Sets) == 0:
			return t, invalid("%s needs at least one set", e.Name)
		case len(e.Sets) > MaxSetsPerLift:
			return t, invalid("%s: at most %d sets", e.Name, MaxSetsPerLift)
		case e.RestSeconds < 0 || e.RestSeconds > MaxRestSeconds:
			return t, invalid("%s: rest_seconds must be 0-%d", e.Name, MaxRestSeconds)
		case len([]rune(e.Notes)) > MaxNotes:
			return t, invalid("%s: notes must be at most %d characters", e.Name, MaxNotes)
		case e.Circuit != "" && !circuitRe.MatchString(e.Circuit):
			return t, invalid("%s: circuit must be 1-16 letters, digits, dashes or underscores", e.Name)
		case e.Amrap && e.Circuit == "":
			return t, invalid("%s: amrap is for circuits: give it a circuit key", e.Name)
		case e.CapSeconds != 0 && !e.Amrap:
			return t, invalid("%s: cap_seconds is for AMRAP circuits", e.Name)
		case e.CapSeconds != 0 && (e.CapSeconds < MinCapSeconds || e.CapSeconds > MaxCapSeconds):
			return t, invalid("%s: cap_seconds must be %d-%d, or 0 for no cap", e.Name, MinCapSeconds, MaxCapSeconds)
		}
		e.Sets = append([]TargetSet(nil), e.Sets...)
		for j, s := range e.Sets {
			if s.Reps < 1 || s.Reps > MaxReps {
				return t, invalid("%s set %d: reps must be 1-%d", e.Name, j+1, MaxReps)
			}
			if err := checkWeight(s.WeightKg); err != nil {
				return t, invalid("%s set %d: %s", e.Name, j+1, err)
			}
		}
		ex[i] = e
	}
	if err := applyCircuitSpecs(ex, t.Circuits); err != nil {
		return t, err
	}
	if err := checkCircuits(ex); err != nil {
		return t, err
	}
	t.Exercises = ex
	t.Circuits = CircuitSpecs(ex)
	return t, nil
}

// applyCircuitSpecs writes circuit-level rounds and round rest onto the
// exercises: an exercise with one set gets that set repeated for each round,
// and the last exercise's rest_seconds becomes the rest between rounds. An
// exercise whose sets already number the rounds is left as is; any other
// count disagrees and is refused. Amrap turns as many rounds as possible
// on or off for every exercise in the circuit; rounds alone turn it off.
func applyCircuitSpecs(ex []Exercise, specs []CircuitSpec) error {
	byKey := map[string]Circuit{}
	for _, c := range Circuits(ex) {
		byKey[c.Key] = c
	}
	seen := map[string]bool{}
	for _, sp := range specs {
		key := strings.TrimSpace(sp.Key)
		if seen[key] {
			return invalid("circuits: %s is listed twice", key)
		}
		seen[key] = true
		c, ok := byKey[key]
		switch {
		case !ok:
			return invalid("circuits: no exercise is in circuit %s", key)
		case sp.Rounds < 0 || sp.Rounds > MaxSetsPerLift:
			return invalid("circuit %s: rounds must be 1-%d, or amrap for as many as possible", key, MaxSetsPerLift)
		case sp.Rounds > 0 && sp.Amrap != nil && *sp.Amrap:
			return invalid("circuit %s: give rounds or amrap, not both", key)
		case sp.Rounds == 0 && sp.Amrap != nil && !*sp.Amrap && c.Amrap(ex):
			return invalid("circuit %s: with amrap false, give its rounds too", key)
		case sp.RoundRestSeconds != nil && (*sp.RoundRestSeconds < 0 || *sp.RoundRestSeconds > MaxRestSeconds):
			return invalid("circuit %s: round_rest_seconds must be 0-%d", key, MaxRestSeconds)
		case sp.CapSeconds != nil && *sp.CapSeconds != 0 && (*sp.CapSeconds < MinCapSeconds || *sp.CapSeconds > MaxCapSeconds):
			return invalid("circuit %s: cap_seconds must be %d-%d, or 0 for no cap", key, MinCapSeconds, MaxCapSeconds)
		case sp.CapSeconds != nil && *sp.CapSeconds != 0 && sp.Rounds > 0:
			return invalid("circuit %s: cap_seconds is for AMRAP circuits, not a number of rounds", key)
		case sp.CapSeconds != nil && *sp.CapSeconds != 0 && !c.Amrap(ex) && (sp.Amrap == nil || !*sp.Amrap):
			return invalid("circuit %s: cap_seconds is for AMRAP circuits: give amrap true too", key)
		}
		if n := sp.Rounds; n > 0 {
			// A number of rounds is not AMRAP, whatever the exercises say.
			for i := c.Start; i < c.End; i++ {
				ex[i].Amrap, ex[i].CapSeconds = false, 0
			}
			for i := c.Start; i < c.End; i++ {
				switch sets := ex[i].Sets; len(sets) {
				case n:
				case 1:
					ex[i].Sets = make([]TargetSet, n)
					for j := range ex[i].Sets {
						ex[i].Sets[j] = sets[0]
					}
				default:
					return invalid("circuit %s has %d rounds, but %s has %d sets: give it one set, or %d",
						key, n, ex[i].Name, len(sets), n)
				}
			}
		}
		if sp.RoundRestSeconds != nil {
			ex[c.End-1].RestSeconds = *sp.RoundRestSeconds
		}
		if sp.Amrap != nil {
			// Turning AMRAP on keeps each exercise's one set, the target
			// for every round. Repeats of it go; different sets would be
			// lost, so they're refused.
			for i := c.Start; i < c.End; i++ {
				if *sp.Amrap {
					for _, x := range ex[i].Sets[1:] {
						if x != ex[i].Sets[0] {
							return invalid("circuit %s is as many rounds as possible, but %s has different sets: give it one set, the target for every round",
								key, ex[i].Name)
						}
					}
					ex[i].Sets = ex[i].Sets[:1]
				}
				ex[i].Amrap = *sp.Amrap
				if !*sp.Amrap {
					ex[i].CapSeconds = 0
				}
			}
		}
		if sp.CapSeconds != nil {
			for i := c.Start; i < c.End; i++ {
				ex[i].CapSeconds = *sp.CapSeconds
			}
		}
	}
	return nil
}

// CircuitSpecs reads each circuit's rounds and rest between rounds off the
// exercises, in order.
func CircuitSpecs(ex []Exercise) []CircuitSpec {
	var out []CircuitSpec
	for _, c := range Circuits(ex) {
		rest := ex[c.End-1].RestSeconds
		sp := CircuitSpec{Key: c.Key, Rounds: c.Rounds(ex), RoundRestSeconds: &rest}
		if c.Amrap(ex) {
			amrap := true
			sp.Rounds, sp.Amrap = 0, &amrap
			if cap := c.Cap(ex); cap > 0 {
				sp.CapSeconds = &cap
			}
		}
		out = append(out, sp)
	}
	return out
}

// Circuit is a run of adjacent exercises sharing a circuit key: [Start, End).
type Circuit struct {
	Key        string
	Start, End int
}

// Rounds is how many times the circuit goes round: every member has one
// set per round.
func (c Circuit) Rounds(ex []Exercise) int { return len(ex[c.Start].Sets) }

// Amrap reports a circuit done for as many rounds as possible.
func (c Circuit) Amrap(ex []Exercise) bool { return ex[c.Start].Amrap }

// Cap is an AMRAP circuit's time box in seconds, 0 for none.
func (c Circuit) Cap(ex []Exercise) int { return ex[c.Start].CapSeconds }

// Circuits finds the circuits in a list of exercises, in order.
func Circuits(ex []Exercise) []Circuit {
	var out []Circuit
	for i := 0; i < len(ex); {
		if ex[i].Circuit == "" {
			i++
			continue
		}
		j := i + 1
		for j < len(ex) && ex[j].Circuit == ex[i].Circuit {
			j++
		}
		out = append(out, Circuit{ex[i].Circuit, i, j})
		i = j
	}
	return out
}

// checkCircuits requires each circuit to be one unbroken run of at least two
// exercises with the same number of sets, all AMRAP or none, and an AMRAP
// circuit's exercises to have one set each.
func checkCircuits(ex []Exercise) error {
	seen := map[string]bool{}
	for _, c := range Circuits(ex) {
		if seen[c.Key] {
			return invalid("circuit %s: its exercises must be next to each other", c.Key)
		}
		seen[c.Key] = true
		if c.End-c.Start < 2 {
			return invalid("circuit %s needs at least two exercises", c.Key)
		}
		n := c.Rounds(ex)
		for _, e := range ex[c.Start+1 : c.End] {
			if e.Amrap != c.Amrap(ex) {
				return invalid("circuit %s: amrap must be set on every exercise in it or none (%s and %s differ)",
					c.Key, ex[c.Start].Name, e.Name)
			}
			if e.CapSeconds != c.Cap(ex) {
				return invalid("circuit %s: cap_seconds must be the same on every exercise in it (%s and %s differ)",
					c.Key, ex[c.Start].Name, e.Name)
			}
			if len(e.Sets) != n {
				return invalid("circuit %s: every exercise needs the same number of sets (%s has %d, %s has %d)",
					c.Key, ex[c.Start].Name, n, e.Name, len(e.Sets))
			}
		}
		if !c.Amrap(ex) && c.Cap(ex) != 0 {
			return invalid("circuit %s: cap_seconds is for AMRAP circuits", c.Key)
		}
		if c.Amrap(ex) && n != 1 {
			return invalid("circuit %s is as many rounds as possible: give each exercise one set, the target for every round", c.Key)
		}
	}
	return nil
}

// CircuitOf returns the circuit exercise i belongs to, if any.
func CircuitOf(ex []Exercise, i int) (Circuit, bool) {
	for _, c := range Circuits(ex) {
		if i >= c.Start && i < c.End {
			return c, true
		}
	}
	return Circuit{}, false
}

func checkWeight(w float64) error {
	if math.IsNaN(w) || w < 0 || w > MaxWeightKg {
		return fmt.Errorf("weight_kg must be 0-%d", MaxWeightKg)
	}
	if q := w / WeightStepKg; math.Abs(q-math.Round(q)) > 1e-9 {
		return fmt.Errorf("weight_kg must be in steps of %g kg", WeightStepKg)
	}
	return nil
}

// DeleteTemplate removes a template and every plan that names it (plans
// reference templates, and a plan without its template means nothing).
// Sessions keep their own copy of the plan, so history is untouched.
func (s *Store) DeleteTemplate(ctx context.Context, id string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }() // a no-op once committed
	if _, err := tx.ExecContext(ctx, `DELETE FROM plans WHERE template_id = ?`, id); err != nil {
		return err
	}
	res, err := tx.ExecContext(ctx, `DELETE FROM templates WHERE id = ?`, id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return tx.Commit()
}

// PlannedDates lists the dates on or after from (YYYY-MM-DD) that a template
// is planned for, soonest first.
func (s *Store) PlannedDates(ctx context.Context, templateID, from string) ([]string, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT date FROM plans WHERE template_id = ? AND date >= ? ORDER BY date`, templateID, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var d string
		if err := rows.Scan(&d); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// LastDone maps each template to when a finished session of it last started.
func (s *Store) LastDone(ctx context.Context) (map[string]int64, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT template_id, MAX(started_at) FROM sessions WHERE finished_at IS NOT NULL GROUP BY template_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int64{}
	for rows.Next() {
		var id string
		var at int64
		if err := rows.Scan(&id, &at); err != nil {
			return nil, err
		}
		out[id] = at
	}
	return out, rows.Err()
}

// SplitAmrap divides sets by whether their session planned them in an AMRAP
// circuit, looking each session's plan up once (plans caches them across
// calls; a session gone since counts as not AMRAP). An AMRAP set is a round
// run until the athlete stopped, not a planned set, so progression and
// suggestions keep the two apart.
func (s *Store) SplitAmrap(ctx context.Context, sets []Set, plans map[string][]Exercise) (amrap, other []Set, err error) {
	for _, x := range sets {
		p, ok := plans[x.SessionID]
		if !ok {
			sess, err := s.GetSession(ctx, x.SessionID)
			if err != nil && !errors.Is(err, ErrNotFound) {
				return nil, nil, err
			}
			p = sess.Plan
			plans[x.SessionID] = p
		}
		if i := x.ExerciseIndex; i >= 0 && i < len(p) && p[i].Amrap {
			amrap = append(amrap, x)
		} else {
			other = append(other, x)
		}
	}
	return amrap, other, nil
}
