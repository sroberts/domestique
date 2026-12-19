package push

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSend(t *testing.T) {
	var got Message
	var auth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		auth = r.Header.Get("Authorization")
		if r.URL.Path != "/v1/send" || r.Method != http.MethodPost {
			http.NotFound(w, r)
			return
		}
		_ = json.NewDecoder(r.Body).Decode(&got)
		w.WriteHeader(http.StatusAccepted)
		_, _ = w.Write([]byte(`{"devices":2}`))
	}))
	defer srv.Close()
	c := &Client{URL: srv.URL, Token: "opush_test"}
	n, err := c.Send(context.Background(), Message{Title: "Bed by 22:40", Path: "/", Tag: "bedtime"})
	if err != nil || n != 2 {
		t.Fatalf("send = %d, %v", n, err)
	}
	if auth != "Bearer opush_test" || got.Title != "Bed by 22:40" || got.Tag != "bedtime" {
		t.Errorf("sent %q with %+v", auth, got)
	}
}

func TestSendErrors(t *testing.T) {
	for status, later := range map[int]bool{429: true, 503: true, 500: true, 400: false, 401: false} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(status)
			_, _ = w.Write([]byte(`{"error":"no"}`))
		}))
		_, err := (&Client{URL: srv.URL, Token: "t"}).Send(context.Background(), Message{Title: "x"})
		srv.Close()
		if err == nil || errors.Is(err, ErrLater) != later {
			t.Errorf("%d: err = %v, want later=%v", status, err, later)
		}
	}
	// Nothing listening: try later, not a failure of the request.
	if _, err := (&Client{URL: "http://127.0.0.1:1", Token: "t"}).Send(context.Background(), Message{Title: "x"}); !errors.Is(err, ErrLater) {
		t.Errorf("unreachable: %v", err)
	}
}

func TestFromEnv(t *testing.T) {
	t.Setenv("OUTPOST_PUSH_URL", "")
	t.Setenv("OUTPOST_PUSH_TOKEN", "opush_x")
	if FromEnv() != nil {
		t.Error("a client with no URL")
	}
	t.Setenv("OUTPOST_PUSH_URL", "http://127.0.0.1:47903/")
	if c := FromEnv(); c == nil || c.URL != "http://127.0.0.1:47903" {
		t.Errorf("client = %+v", c)
	}
}
