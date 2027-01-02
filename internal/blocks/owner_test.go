package blocks

import (
	"bytes"
	"context"
	"log/slog"
	"strings"
	"testing"

	"domestique/internal/store"
)

// A second Outpost user opening the app doesn't become who events are for.
func TestRecorderKeepsTheFirstUser(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	var logs bytes.Buffer
	rc := &Recorder{Log: slog.New(slog.NewTextHandler(&logs, nil)), Store: func() *store.Store { return st }}

	rc.saw(ctx, "alice", "https://a.example")
	rc.saw(ctx, "bob", "https://a.example")
	rc.saw(ctx, "bob", "https://b.example")
	if u, _ := st.BusUser(ctx); u != "alice" {
		t.Fatalf("owner %q", u)
	}
	if o, _ := st.SyncState(ctx, store.KeyBusOrigin); o != "https://b.example" {
		t.Fatalf("origin %q", o)
	}
	if n := strings.Count(logs.String(), "owner recorded"); n != 1 || !strings.Contains(logs.String(), "owner=alice") || !strings.Contains(logs.String(), "DOMESTIQUE_OWNER") {
		t.Fatalf("logged %d times: %s", n, logs.String())
	}

	// An install that already has an owner (an upgrade, or DOMESTIQUE_OWNER)
	// keeps them, and says nothing.
	logs.Reset()
	rc2 := &Recorder{Log: rc.Log, Store: rc.Store}
	rc2.saw(ctx, "bob", "https://b.example")
	if u, _ := st.BusUser(ctx); u != "alice" || logs.Len() != 0 {
		t.Fatalf("owner %q, logs %q", u, logs.String())
	}
}
