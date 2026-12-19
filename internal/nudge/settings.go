// Package nudge puts a few of Today's prompts on the athlete's phone, through
// Outpost's push service: the day's call, the bedtime target, a check-in
// after a ride, and the evening log. Each is off until the athlete turns it
// on in Settings, and each goes at most once per day (per workout, for a
// check-in). What to say and when comes from the same handlers the app
// reads, so a nudge never disagrees with the screen it opens.
package nudge

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"

	"domestique/internal/store"
)

// Settings are which nudges the athlete wants.
type Settings struct {
	Call    bool `json:"call"`    // the day's call, once recovery is scored
	Bedtime bool `json:"bedtime"` // half an hour before Bed by
	CheckIn bool `json:"checkin"` // after a ride, until it's checked in
	Evening bool `json:"evening"` // the evening log, if it isn't logged
	// EveningAt is when the evening log nudge goes, "HH:MM" between 18:00
	// and 23:59 (the card shows from 18:00).
	EveningAt string `json:"evening_at"`
}

// DefaultEveningAt is when the evening nudge goes unless Settings says.
const DefaultEveningAt = "21:00"

const settingsKey = "notifications"

// Any reports whether any nudge is on.
func (s Settings) Any() bool { return s.Call || s.Bedtime || s.CheckIn || s.Evening }

var eveningClock = regexp.MustCompile(`^(1[89]|2[0-3]):[0-5][0-9]$`)

// ErrEveningAt is an evening time outside 18:00 to 23:59.
var ErrEveningAt = errors.New("evening_at must be HH:MM between 18:00 and 23:59")

// Valid checks s, filling in the default evening time.
func (s *Settings) Valid() error {
	if s.EveningAt == "" {
		s.EveningAt = DefaultEveningAt
	}
	if !eveningClock.MatchString(s.EveningAt) {
		return ErrEveningAt
	}
	return nil
}

// Load reads the athlete's settings: everything off until they're saved.
func Load(ctx context.Context, st *store.Store) Settings {
	s := Settings{EveningAt: DefaultEveningAt}
	if v, err := st.Athlete(ctx, settingsKey); err == nil {
		_ = json.Unmarshal([]byte(v), &s)
	}
	if s.Valid() != nil {
		s.EveningAt = DefaultEveningAt
	}
	return s
}

// Save stores s, which must be Valid.
func Save(ctx context.Context, st *store.Store, s Settings) error {
	if err := s.Valid(); err != nil {
		return err
	}
	b, _ := json.Marshal(s)
	return st.SetAthlete(ctx, settingsKey, string(b))
}
