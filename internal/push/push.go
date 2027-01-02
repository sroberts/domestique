// Package push sends notifications to the athlete's devices through
// Outpost's Web Push service (service spec §17). Outpost owns the keys, the
// subscriptions and the devices. Every message names the owner in To (§20):
// one install holds one athlete, and a message naming no one goes to
// everyone who can open Domestique, recovery and sleep included.
package push

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

// Message is one notification. Title is required; the rest is optional.
type Message struct {
	// To is the Outpost usernames it is for. Callers always set it: empty
	// means everyone who can open the app.
	To    []string `json:"to,omitempty"`
	Title string   `json:"title"`
	Body  string   `json:"body,omitempty"`
	// Path is where tapping it goes, on Domestique's own host.
	Path string `json:"path,omitempty"`
	// Tag replaces an earlier notification with the same tag on the device.
	Tag string `json:"tag,omitempty"`
	// TTL is how long, in seconds, a push service holds it for a device
	// that's off. A nudge for tonight is no use tomorrow.
	TTL int `json:"ttl,omitempty"`
}

// Client sends to Outpost's push service.
type Client struct {
	URL   string // OUTPOST_PUSH_URL, loopback
	Token string // OUTPOST_PUSH_TOKEN; never logged
	HTTP  *http.Client
}

// FromEnv is the client Outpost's variables describe, or nil when they're
// unset: the gateway is off or push isn't set up, and there are no
// notifications.
func FromEnv() *Client {
	u, tok := strings.TrimRight(os.Getenv("OUTPOST_PUSH_URL"), "/"), os.Getenv("OUTPOST_PUSH_TOKEN")
	if u == "" || tok == "" {
		return nil
	}
	return &Client{URL: u, Token: tok, HTTP: &http.Client{Timeout: 10 * time.Second}}
}

// ErrLater is a send that may go through if tried again: Outpost isn't
// ready, the hour's sends are used up, or it couldn't be reached.
var ErrLater = errors.New("push: try again later")

// Send queues m for the athlete's devices and returns how many it was
// queued for; 0 is a normal answer (notifications off, or muted).
func (c *Client) Send(ctx context.Context, m Message) (int, error) {
	body, err := json.Marshal(m)
	if err != nil {
		return 0, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.URL+"/v1/send", bytes.NewReader(body))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Authorization", "Bearer "+c.Token)
	req.Header.Set("Content-Type", "application/json")
	hc := c.HTTP
	if hc == nil {
		hc = http.DefaultClient
	}
	resp, err := hc.Do(req)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", ErrLater, err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	var out struct {
		Devices int    `json:"devices"`
		Error   string `json:"error"`
	}
	_ = json.Unmarshal(raw, &out)
	switch {
	case resp.StatusCode == http.StatusAccepted || resp.StatusCode == http.StatusOK:
		return out.Devices, nil
	case resp.StatusCode == http.StatusTooManyRequests || resp.StatusCode == http.StatusServiceUnavailable || resp.StatusCode >= 500:
		return 0, fmt.Errorf("%w: %d %s", ErrLater, resp.StatusCode, out.Error)
	default:
		return 0, fmt.Errorf("push: %d %s", resp.StatusCode, out.Error)
	}
}
