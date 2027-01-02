package nudge

import (
	"bytes"
	"context"
	"log/slog"
	"strings"
	"testing"
)

func TestNudgesNameTheOwner(t *testing.T) {
	ctx := context.Background()
	n, api, p := setup(t, Settings{Call: true})
	var logs bytes.Buffer
	n.Log = slog.New(slog.NewTextHandler(&logs, nil))
	owner := ""
	n.Owner = func(context.Context) (string, error) { return owner, nil }
	day := "2026-12-14"
	api.set("/v1/today", today(day, "Train as planned.", false))

	// No owner yet: nothing is read or sent, and it is said once.
	n.Tick(ctx, at(day, "06:00"))
	n.Tick(ctx, at(day, "06:01"))
	if len(api.asked) != 0 || len(p.sent) != 0 {
		t.Fatalf("asked %v, sent %v", api.asked, p.sent)
	}
	if c := strings.Count(logs.String(), "no owner yet"); c != 1 {
		t.Fatalf("said %d times: %s", c, logs.String())
	}

	// Once there is one, the nudge that was waiting goes to them alone.
	owner = "alice"
	n.Tick(ctx, at(day, "06:02"))
	if len(p.sent) != 1 || len(p.sent[0].To) != 1 || p.sent[0].To[0] != "alice" {
		t.Fatalf("sent %+v", p.sent)
	}
}

func TestRunNeedsAnOwner(t *testing.T) {
	n, _, _ := setup(t, Settings{Call: true})
	var logs bytes.Buffer
	n.Log = slog.New(slog.NewTextHandler(&logs, nil))
	n.Run(context.Background()) // returns at once rather than send to everyone
	if !strings.Contains(logs.String(), "nudges off") {
		t.Fatalf("logs: %s", logs.String())
	}
}
