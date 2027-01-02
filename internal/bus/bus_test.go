package bus

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"strings"
	"testing"
	"time"

	"github.com/nats-io/nats.go/jetstream"

	"domestique/internal/store"
)

// fakeMsg is a delivered message that records how it was answered.
type fakeMsg struct {
	jetstream.Msg
	subject string
	data    string
	answer  string // ack | nak | term
	reason  string
}

func (m *fakeMsg) Data() []byte                     { return []byte(m.data) }
func (m *fakeMsg) Subject() string                  { return m.subject }
func (m *fakeMsg) Ack() error                       { m.answer = "ack"; return nil }
func (m *fakeMsg) Nak() error                       { m.answer = "nak"; return nil }
func (m *fakeMsg) NakWithDelay(time.Duration) error { m.answer = "nak"; return nil }
func (m *fakeMsg) TermWithReason(reason string) error {
	m.answer, m.reason = "term", reason
	return nil
}

func TestHandleRefusesWhatCanNeverSucceed(t *testing.T) {
	ctx := context.Background()
	st, err := store.Open(ctx, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	b := &Bus{App: "domestique", Store: st, Log: slog.New(slog.NewTextHandler(io.Discard, nil))}
	const subject = "outpost.span.block.moved"
	const private = "hunter2-private"

	var handled []string
	h := func(_ context.Context, e Event) error {
		handled = append(handled, e.ID)
		switch e.ID {
		case "unreadable":
			e.Refuse("data is not what this app reads")
		case "failing":
			return errors.New("store is away")
		}
		return nil
	}
	for _, tc := range []struct {
		name, data, answer, reason string
		handled                    bool
	}{
		{"not an envelope", `{"id": "` + private, "term", "not a CloudEvents JSON envelope", false},
		{"no id", `{"specversion":"1.0","outpostuser":"alice","data":"` + private + `"}`, "term", "no CloudEvents id", false},
		{"no user", `{"specversion":"1.0","id":"nouser"}`, "ack", "", false},
		{"fine", `{"specversion":"1.0","id":"fine","outpostuser":"alice"}`, "ack", "", true},
		{"a repeat", `{"specversion":"1.0","id":"fine","outpostuser":"alice"}`, "ack", "", false},
		{"refused by the handler", `{"specversion":"1.0","id":"unreadable","outpostuser":"alice","data":"` + private + `"}`, "term", "data is not what this app reads", true},
		{"a failure worth another try", `{"specversion":"1.0","id":"failing","outpostuser":"alice"}`, "nak", "", true},
	} {
		handled = nil
		m := &fakeMsg{subject: subject, data: tc.data}
		b.handle(ctx, m, h)
		if m.answer != tc.answer || !strings.Contains(m.reason, tc.reason) || (len(handled) == 1) != tc.handled {
			t.Errorf("%s: %s %q, handled %v", tc.name, m.answer, m.reason, handled)
		}
		if strings.Contains(m.reason, private) {
			t.Errorf("%s: the reason quotes the payload: %q", tc.name, m.reason)
		}
	}
}

// Refuse on an event that didn't come from the bus does nothing.
func TestRefuseOffTheBus(t *testing.T) {
	Event{ID: "x"}.Refuse("why")
}
