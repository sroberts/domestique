package store

import (
	"context"
	"strings"
)

// The athlete's choice of muscle group for an exercise, by its lower-case
// name, lives in sync_state beside the aliases; names without one take the
// group their name suggests (internal/strength).

// GroupPrefix is the sync_state key prefix, followed by the lower-case name.
const GroupPrefix = "exercise-group:"

func groupKey(name string) string {
	return GroupPrefix + strings.ToLower(strings.Join(strings.Fields(name), " "))
}

// ExerciseGroups maps lower-case exercise names to the group the athlete
// chose for them.
func (s *Store) ExerciseGroups(ctx context.Context) (map[string]string, error) {
	m, err := s.SyncStatePrefix(ctx, GroupPrefix)
	if err != nil {
		return nil, err
	}
	out := make(map[string]string, len(m))
	for k, v := range m {
		if v != "" {
			out[strings.TrimPrefix(k, GroupPrefix)] = v
		}
	}
	return out, nil
}

// PutExerciseGroup stores the athlete's group for name.
func (s *Store) PutExerciseGroup(ctx context.Context, name, group string) error {
	return s.SetSyncState(ctx, groupKey(name), group)
}

// DeleteExerciseGroup forgets the athlete's group for name, so its name's
// suggestion counts again. An empty value reads as none chosen.
func (s *Store) DeleteExerciseGroup(ctx context.Context, name string) error {
	return s.SetSyncState(ctx, groupKey(name), "")
}
