package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
)

func TestWarningsAndErrorsGoToStderr(t *testing.T) {
	var out, errb bytes.Buffer
	log := newSplitLogger(&out, &errb).With("app", "domestique").WithGroup("g")
	log.Debug("hidden")
	log.Info("ready", "port", 1)
	log.Warn("load recalc", "err", "x")
	log.Error("fatal", "err", "y")

	levels := func(b *bytes.Buffer) []string {
		var got []string
		for _, line := range strings.Split(strings.TrimSpace(b.String()), "\n") {
			var rec map[string]any
			if err := json.Unmarshal([]byte(line), &rec); err != nil {
				t.Fatalf("not JSON: %q", line)
			}
			if rec["app"] != "domestique" {
				t.Errorf("attrs lost: %q", line)
			}
			got = append(got, rec["level"].(string))
		}
		return got
	}
	if got := strings.Join(levels(&out), ","); got != "INFO" {
		t.Errorf("stdout levels %s, want INFO", got)
	}
	if got := strings.Join(levels(&errb), ","); got != "WARN,ERROR" {
		t.Errorf("stderr levels %s, want WARN,ERROR", got)
	}
}
