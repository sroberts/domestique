package push

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestSendNamesWhoItIsFor(t *testing.T) {
	var got map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&got)
		w.WriteHeader(http.StatusAccepted)
	}))
	defer srv.Close()
	if _, err := (&Client{URL: srv.URL, Token: "t"}).Send(context.Background(), Message{To: []string{"alice"}, Title: "x"}); err != nil {
		t.Fatal(err)
	}
	to, _ := got["to"].([]any)
	if len(to) != 1 || to[0] != "alice" {
		t.Fatalf("to = %v", got["to"])
	}
}
