package store

import "context"

// StepPeriod is the steps counted over one stretch, as a source reports
// them: for Whoop, one cycle (sleep onset to the next sleep onset).
type StepPeriod struct {
	ID      string `json:"id"`   // "whoop:<cycle id>"
	Date    string `json:"date"` // the local day the period covers
	StartAt int64  `json:"start_at"`
	EndAt   *int64 `json:"end_at"` // nil while it's still running
	Steps   int    `json:"steps"`
	Source  string `json:"source"`
	// UpdatedAt is when the source last counted (epoch ms).
	UpdatedAt int64 `json:"updated_at"`
}

// DaySteps is one day's step count.
type DaySteps struct {
	Date  string `json:"date"`
	Steps int    `json:"steps"`
	// Partial is set while the day's count is still going up.
	Partial bool `json:"partial,omitempty"`
	// AsOf is when the count was last updated (epoch ms), so a running
	// count can say how current it is.
	AsOf int64 `json:"as_of,omitempty"`
}

// PutSteps upserts one period's count. A running cycle is written again on
// each sync as its count grows.
func (s *Store) PutSteps(ctx context.Context, p StepPeriod) error {
	_, err := s.db.ExecContext(ctx, `
		INSERT INTO steps (id, date, start_at, end_at, steps, source, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET date = excluded.date, start_at = excluded.start_at,
			end_at = excluded.end_at, steps = excluded.steps, source = excluded.source,
			updated_at = excluded.updated_at`,
		p.ID, p.Date, p.StartAt, p.EndAt, p.Steps, p.Source, p.UpdatedAt)
	return err
}

// StepsRange is each day's steps from from to to (inclusive), oldest first.
// Days without a count are left out.
func (s *Store) StepsRange(ctx context.Context, from, to string) ([]DaySteps, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT date, SUM(steps), MAX(end_at IS NULL), MAX(updated_at) FROM steps
		WHERE date BETWEEN ? AND ? GROUP BY date ORDER BY date`, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []DaySteps{}
	for rows.Next() {
		var d DaySteps
		if err := rows.Scan(&d.Date, &d.Steps, &d.Partial, &d.AsOf); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// GetSteps is one day's steps, or ErrNotFound.
func (s *Store) GetSteps(ctx context.Context, date string) (DaySteps, error) {
	ds, err := s.StepsRange(ctx, date, date)
	if err != nil {
		return DaySteps{}, err
	}
	if len(ds) == 0 {
		return DaySteps{}, ErrNotFound
	}
	return ds[0], nil
}

// StepIDsSince is SourceIDsSince for step periods.
func (s *Store) StepIDsSince(ctx context.Context, prefix string, since int64) ([]string, error) {
	return s.ids(ctx, `SELECT id FROM steps WHERE id LIKE ? || '%' AND start_at >= ?`, prefix, since)
}

// DeleteSteps removes one period, e.g. when the source no longer has a count for it.
func (s *Store) DeleteSteps(ctx context.Context, id string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM steps WHERE id = ?`, id)
	return err
}
