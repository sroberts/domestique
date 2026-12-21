package store

import (
	"context"
	"encoding/json"
	"errors"
)

// Goal is the one event the athlete is training for: a date to be ready by,
// and the form (TSB) wanted on the day.
type Goal struct {
	Date    string `json:"date"` // YYYY-MM-DD, athlete's local date
	Name    string `json:"name"`
	FormMin int    `json:"form_min"`
	FormMax int    `json:"form_max"`
	// Forecasts are the form the plan pointed to on the day, recorded once
	// in each stretch before it ("14": 8 to 14 days out, "7": 2 to 7, "1":
	// the day before), so the day can be scored against what was expected.
	Forecasts map[string]Forecast `json:"forecasts,omitempty"`
	UpdatedAt int64               `json:"updated_at"`
}

// Forecast is the form projected for the goal day, so many days out.
type Forecast struct {
	DaysOut int     `json:"days_out"`
	TSB     float64 `json:"tsb"`
}

const goalKey = "goal"

// GetGoal returns the goal, or ErrNotFound when there is none.
func (s *Store) GetGoal(ctx context.Context) (Goal, error) {
	v, err := s.SyncState(ctx, goalKey)
	if err == nil && v == "" {
		err = ErrNotFound
	}
	if err != nil {
		return Goal{}, err
	}
	var g Goal
	if err := json.Unmarshal([]byte(v), &g); err != nil {
		return Goal{}, errors.Join(ErrNotFound, err)
	}
	return g, nil
}

// PutGoal saves the goal, replacing any other.
func (s *Store) PutGoal(ctx context.Context, g Goal) error {
	b, err := json.Marshal(g)
	if err != nil {
		return err
	}
	return s.SetSyncState(ctx, goalKey, string(b))
}

// DeleteGoal clears the goal.
func (s *Store) DeleteGoal(ctx context.Context) error {
	return s.SetSyncState(ctx, goalKey, "")
}

// LiftPlansBetween lists the strength sessions planned from one date to
// another (YYYY-MM-DD, both included), by date.
func (s *Store) LiftPlansBetween(ctx context.Context, from, to string) ([]LiftPlan, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT id, date, template_id FROM plans WHERE date >= ? AND date <= ? ORDER BY date`, from, to)
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()
	var out []LiftPlan
	for rows.Next() {
		var p LiftPlan
		if err := rows.Scan(&p.ID, &p.Date, &p.TemplateID); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}
