// Package bus connects Domestique to the Outpost event bus (outpost-spec §19):
// NATS JetStream, CloudEvents 1.0 envelopes, subjects
// outpost.<app>.<object>.<action>. docs/bus.md is what other apps build
// against.
//
// Domestique publishes from the store's outbox: triggers note each plan
// whose card may have changed in the same transaction as the change, Flush
// turns those into queued events, and Publish sends the queue in order,
// marking each event sent once JetStream has stored it. A
// publish retried after a crash carries the same CloudEvents id, which is
// also its JetStream message ID, so the bus drops the copy.
//
// Consuming is Subscribe: a durable pull consumer Outpost provisioned from
// the manifest, with every event deduplicated on the publishing app and its
// id, and acknowledged only after its handler's writes have committed.
package bus

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"time"

	"github.com/nats-io/nats.go"
	"github.com/nats-io/nats.go/jetstream"

	"domestique/internal/store"
)

// Stream is Outpost's event stream.
const Stream = "OUTPOST"

const (
	// keepSent is how long published events stay in the outbox, for
	// inspection; keepSeen outlasts the bus's seven days of redelivery.
	keepSent = 24 * time.Hour
	keepSeen = 8 * 24 * time.Hour
	// stale is when an event never published is given up: the bus would
	// have dropped it by now anyway.
	stale = 7 * 24 * time.Hour
	batch = 100
)

// Event is a CloudEvents 1.0 envelope in JSON structured mode.
type Event struct {
	SpecVersion     string          `json:"specversion"`
	ID              string          `json:"id"`
	Source          string          `json:"source"`
	Type            string          `json:"type"`
	Time            time.Time       `json:"time"`
	Subject         string          `json:"subject,omitempty"`
	DataContentType string          `json:"datacontenttype,omitempty"`
	OutpostUser     string          `json:"outpostuser,omitempty"`
	Data            json.RawMessage `json:"data,omitempty"`

	// App is the app whose subject the event came on: the only part of an
	// incoming event Outpost vouches for (rule 6). Not part of the JSON.
	App string `json:"-"`

	// refused is where Refuse leaves its reason; set only on an event the
	// bus delivered.
	refused *string
}

// Refuse marks an event of a type the handler does handle as one it can
// never act on (a payload it can't read): once the handler returns nil the
// bus sends it to the dead letters with reason, rather than acknowledge it
// as handled or redeliver it to fail again. The operator reads reason, so
// it says what is wrong and carries nothing from the payload. On an event
// that didn't come from the bus it does nothing.
func (e Event) Refuse(reason string) {
	if e.refused != nil {
		*e.refused = reason
	}
}

// Bus is a connection to the event bus.
type Bus struct {
	App   string // OUTPOST_APP: the subject prefix outpost.<App>.
	Store *store.Store
	Log   *slog.Logger
	// Flush, when set, runs before each send: it queues what changed.
	Flush func(context.Context) error

	url, creds string
	conn       sync.Mutex // guards nc and js, set by the first connect that works
	nc         *nats.Conn
	js         jetstream.JetStream
	mu         sync.Mutex // one handler at a time: the store has one writer anyway
}

// New returns a bus that connects to url with the credentials file at
// creds when first used, and keeps trying until it can: a bus that is down,
// or credentials Outpost hasn't written yet, only delay events, which queue
// in the outbox meanwhile. nats.UserCredentials reads the file on every
// connect, so credentials Outpost re-mints are picked up (rule 7).
func New(url, creds, app string, st *store.Store, log *slog.Logger) *Bus {
	return &Bus{App: app, Store: st, Log: log, url: url, creds: creds}
}

// jetStream returns the connection, connecting if it isn't yet.
func (b *Bus) jetStream() (jetstream.JetStream, error) {
	b.conn.Lock()
	defer b.conn.Unlock()
	if b.js != nil {
		return b.js, nil
	}
	nc, err := nats.Connect(b.url,
		nats.UserCredentials(b.creds),
		nats.Name("domestique"),
		nats.RetryOnFailedConnect(true),
		nats.MaxReconnects(-1),
		nats.ReconnectWait(2*time.Second),
		nats.DisconnectErrHandler(func(_ *nats.Conn, err error) {
			if err != nil {
				b.Log.Warn("bus disconnected", "err", err.Error())
			}
		}),
		nats.ReconnectHandler(func(*nats.Conn) { b.Log.Info("bus reconnected") }),
	)
	if err != nil {
		return nil, fmt.Errorf("bus: %w", err)
	}
	js, err := jetstream.New(nc)
	if err != nil {
		nc.Close()
		return nil, fmt.Errorf("bus: %w", err)
	}
	b.nc, b.js = nc, js
	return js, nil
}

// Close drops the connection, if there is one.
func (b *Bus) Close() {
	b.conn.Lock()
	defer b.conn.Unlock()
	if b.nc != nil {
		b.nc.Close()
	}
}

// Publish sends queued events every interval until ctx ends.
func (b *Bus) Publish(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	var pruned time.Time
	failing := false
	for {
		var n int
		var err error
		if b.Flush != nil {
			err = b.Flush(ctx)
		}
		if err == nil {
			n, err = b.Drain(ctx)
		}
		switch {
		case err != nil && ctx.Err() == nil && !failing:
			// Logged once per outage; the queue waits for the bus.
			b.Log.Warn("bus publish", "err", err.Error())
			failing = true
		case err == nil:
			if failing {
				b.Log.Info("bus publishing again", "sent", n)
			}
			failing = false
		}
		if time.Since(pruned) > time.Hour {
			b.prune(ctx)
			pruned = time.Now()
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// Drain publishes every queued event, oldest first, stopping at the first
// that fails so they arrive in order. It returns how many it sent.
func (b *Bus) Drain(ctx context.Context) (int, error) {
	sent := 0
	for {
		rows, err := b.Store.Unsent(ctx, batch)
		if err != nil || len(rows) == 0 {
			return sent, err
		}
		for _, o := range rows {
			if err := b.send(ctx, o); err != nil {
				return sent, err
			}
			if err := b.Store.MarkSent(ctx, o.Seq); err != nil {
				return sent, err
			}
			sent++
		}
		if len(rows) < batch {
			return sent, nil
		}
	}
}

// errNoUser holds the queue until the gateway has said who uses Domestique.
var errNoUser = errors.New("bus: no Outpost user yet: events wait for the first request through the gateway")

func (b *Bus) send(ctx context.Context, o store.Outgoing) error {
	owner, err := b.Store.BusUser(ctx)
	if err != nil {
		return err
	}
	if owner == "" {
		return errNoUser
	}
	body, err := json.Marshal(Event{
		SpecVersion: "1.0", ID: o.ID, Source: "outpost/" + b.App,
		Type: "outpost." + b.App + "." + o.Name + ".v1", Time: o.At, Subject: o.Object,
		DataContentType: "application/json", OutpostUser: owner, Data: o.Data,
	})
	if err != nil {
		return err
	}
	js, err := b.jetStream()
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	_, err = js.Publish(ctx, "outpost."+b.App+"."+o.Name, body, jetstream.WithMsgID(o.ID))
	return err
}

func (b *Bus) prune(ctx context.Context) {
	now := time.Now()
	dropped, err := b.Store.PruneOutbox(ctx, now.Add(-keepSent), now.Add(-stale))
	if err == nil {
		err = b.Store.PruneSeen(ctx, now.Add(-keepSeen))
	}
	if err != nil && ctx.Err() == nil {
		b.Log.Error("bus prune", "err", err.Error())
	}
	if dropped > 0 {
		b.Log.Warn("bus events dropped unsent after a week", "count", dropped)
	}
}

// Handler acts on one event. It must act only on Event.OutpostUser's data
// (rule 2), ignore types and versions it doesn't know (rule 4) by returning
// nil, call Event.Refuse for one it handles but can never read, and return
// an error only for a failure worth redelivering. An event
// can arrive again if Domestique stops between the handler's writes and the
// acknowledgement, so a handler must tolerate repeats.
type Handler func(ctx context.Context, e Event) error

// ConsumerName is the durable consumer Outpost provisions for app's
// subscription to subject: outpost.span.block.moved for domestique is
// domestique-span-block-moved.
func ConsumerName(app, subject string) string {
	s := strings.TrimPrefix(subject, "outpost.")
	s = strings.NewReplacer(".", "-", "*", "any", ">", "all").Replace(s)
	return app + "-" + s
}

// Subscribe handles events on subject until ctx ends, binding to its
// consumer as soon as the bus is reachable. It returns at once; done is
// closed when it has stopped.
func (b *Bus) Subscribe(ctx context.Context, subject string, h Handler) (done <-chan struct{}) {
	ch := make(chan struct{})
	go func() {
		defer close(ch)
		name := ConsumerName(b.App, subject)
		var cc jetstream.ConsumeContext
		for cc == nil {
			js, err := b.jetStream()
			var cons jetstream.Consumer
			if err == nil {
				cons, err = js.Consumer(ctx, Stream, name)
			}
			if err == nil {
				cc, err = cons.Consume(func(m jetstream.Msg) { b.handle(ctx, m, h) })
			}
			if err != nil {
				if ctx.Err() != nil {
					return
				}
				b.Log.Warn("bus subscribe", "consumer", name, "err", err.Error())
				select {
				case <-ctx.Done():
					return
				case <-time.After(10 * time.Second):
				}
			}
		}
		<-ctx.Done()
		cc.Stop()
		<-cc.Closed()
	}()
	return ch
}

// term refuses an event that can never succeed (§19): it goes to the dead
// letters at once with why, which the operator reads, instead of failing
// five more deliveries first.
func (b *Bus) term(m jetstream.Msg, why string) {
	if err := m.TermWithReason(why); err != nil && !errors.Is(err, nats.ErrConnectionClosed) {
		b.Log.Warn("bus term", "err", err.Error()) // redelivered, and refused again
	}
}

func (b *Bus) handle(ctx context.Context, m jetstream.Msg, h Handler) {
	b.mu.Lock()
	defer b.mu.Unlock()
	var e Event
	if err := json.Unmarshal(m.Data(), &e); err != nil {
		// The decoder's error can quote the payload, so only its kind is kept.
		b.Log.Warn("bus event refused", "subject", m.Subject(), "why", "not a CloudEvents JSON envelope")
		b.term(m, "not a CloudEvents JSON envelope")
		return
	}
	if tok := strings.SplitN(m.Subject(), ".", 3); len(tok) == 3 && tok[0] == "outpost" {
		e.App = tok[1]
	}
	if e.ID == "" {
		// Nothing to deduplicate on, and redelivering won't change that.
		b.Log.Warn("bus event refused", "subject", m.Subject(), "why", "no CloudEvents id")
		b.term(m, "no CloudEvents id: it cannot be deduplicated")
		return
	}
	if e.App == "" || e.OutpostUser == "" {
		// No one it's for: not ours to act on, and not a fault to report.
		b.Log.Warn("bus event ignored", "subject", m.Subject(), "why", "no app or outpostuser")
		_ = m.Ack() // a failed ack means a redelivery, which lands here again
		return
	}
	seen, err := b.Store.Seen(ctx, e.App, e.ID)
	if err != nil {
		b.Log.Error("bus dedupe", "err", err.Error())
		_ = m.Nak() // redelivered; the store may be back
		return
	}
	if seen {
		_ = m.Ack() // handled before; a failed ack means another harmless redelivery
		return
	}
	e.refused = new(string)
	if err := h(ctx, e); err != nil {
		b.Log.Warn("bus handler", "subject", m.Subject(), "id", e.ID, "err", err.Error())
		_ = m.NakWithDelay(5 * time.Second) // redelivered, up to five times
		return
	}
	if why := *e.refused; why != "" {
		b.Log.Warn("bus event refused", "subject", m.Subject(), "id", e.ID, "why", why)
		b.term(m, why)
		return
	}
	if err := b.Store.MarkSeen(ctx, e.App, e.ID); err != nil {
		b.Log.Error("bus mark seen", "err", err.Error())
		_ = m.Nak() // the handler ran; a redelivery runs it again, which handlers tolerate
		return
	}
	if err := m.Ack(); err != nil && !errors.Is(err, nats.ErrConnectionClosed) {
		b.Log.Warn("bus ack", "err", err.Error())
	}
}
