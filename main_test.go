package main

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestValidOwner(t *testing.T) {
	for s, want := range map[string]bool{
		"alice": true, "a": true, "9lives": true, "a.b_c-d": true, strings.Repeat("a", 32): true,
		"": false, "Alice": false, ".alice": false, "-a": false, "_a": false, "a b": false,
		"a@b": false, "é": false, strings.Repeat("a", 33): false,
	} {
		if got := validOwner(s); got != want {
			t.Errorf("validOwner(%q) = %v", s, got)
		}
	}
}

func TestRequestLogCarriesTheGatewaysID(t *testing.T) {
	for _, tc := range []struct {
		name    string
		gateway bool
		header  string
		want    any
	}{
		{"behind the gateway", true, "4f2a9c", "4f2a9c"},
		{"the gateway sent none", true, "", nil},
		{"no gateway: a client's header isn't trusted", false, "4f2a9c", nil},
	} {
		var out bytes.Buffer
		h := logRequests(slog.New(slog.NewJSONHandler(&out, nil)), tc.gateway,
			http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }))
		r := httptest.NewRequest("GET", "/v1/today", nil)
		if tc.header != "" {
			r.Header.Set("X-Outpost-Request-Id", tc.header)
		}
		h.ServeHTTP(httptest.NewRecorder(), r)
		var rec map[string]any
		if err := json.Unmarshal(out.Bytes(), &rec); err != nil {
			t.Fatalf("%s: %q: %v", tc.name, out.String(), err)
		}
		if got, ok := rec["request_id"]; got != tc.want || ok != (tc.want != nil) {
			t.Errorf("%s: request_id = %v (present %v)", tc.name, got, ok)
		}
	}
}
