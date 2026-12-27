package main

import (
	"context"
	"io"
	"log/slog"
)

// splitHandler sends WARN and above to one handler and everything else to
// another, so Outpost files trouble under the err stream (spec §7).
type splitHandler struct {
	out, err slog.Handler
}

func newSplitLogger(stdout, stderr io.Writer) *slog.Logger {
	return slog.New(splitHandler{
		out: slog.NewJSONHandler(stdout, nil),
		err: slog.NewJSONHandler(stderr, nil),
	})
}

func (h splitHandler) pick(l slog.Level) slog.Handler {
	if l >= slog.LevelWarn {
		return h.err
	}
	return h.out
}

func (h splitHandler) Enabled(ctx context.Context, l slog.Level) bool {
	return h.pick(l).Enabled(ctx, l)
}

func (h splitHandler) Handle(ctx context.Context, r slog.Record) error {
	return h.pick(r.Level).Handle(ctx, r)
}

func (h splitHandler) WithAttrs(as []slog.Attr) slog.Handler {
	return splitHandler{out: h.out.WithAttrs(as), err: h.err.WithAttrs(as)}
}

func (h splitHandler) WithGroup(name string) slog.Handler {
	return splitHandler{out: h.out.WithGroup(name), err: h.err.WithGroup(name)}
}
