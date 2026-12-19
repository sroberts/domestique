package api

import (
	"encoding/json"
	"testing"
	"time"
)

func TestNotificationsSettings(t *testing.T) {
	a, _, h := testAPI(t)
	var got notificationsResp
	_ = json.Unmarshal(call(t, h, "GET", "/v1/notifications", "").Body.Bytes(), &got)
	if got.Available || got.Any() || got.EveningAt != "21:00" {
		t.Fatalf("fresh = %+v", got)
	}
	a.Push = true
	w := call(t, h, "PUT", "/v1/notifications", `{"call":true,"evening":true,"evening_at":"22:00"}`)
	if w.Code != 200 {
		t.Fatalf("put: %d %s", w.Code, w.Body)
	}
	_ = json.Unmarshal(w.Body.Bytes(), &got)
	if !got.Available || !got.Call || !got.Evening || got.Bedtime || got.EveningAt != "22:00" {
		t.Fatalf("saved = %+v", got)
	}
	if w := call(t, h, "PUT", "/v1/notifications", `{"evening":true,"evening_at":"16:00"}`); w.Code != 400 {
		t.Errorf("evening at 16:00: %d", w.Code)
	}
}

func TestPendingCheckIn(t *testing.T) {
	_, st, h := testAPI(t)
	if w := call(t, h, "GET", "/v1/checkin/pending", ""); w.Code != 204 {
		t.Fatalf("none: %d %s", w.Code, w.Body)
	}
	putAct(t, st, "a_ride", "ride", time.Now().Add(-2*time.Hour), 3600, "")
	w := call(t, h, "GET", "/v1/checkin/pending", "")
	var got pendingCheckIn
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil || w.Code != 200 || got.Activity.ID != "a_ride" || len(got.Questions) == 0 {
		t.Fatalf("pending: %d %+v %v", w.Code, got, err)
	}
	if w := call(t, h, "PUT", "/v1/activities/a_ride/checkin", `{"effort":"easy"}`); w.Code != 200 {
		t.Fatalf("check in: %d %s", w.Code, w.Body)
	}
	if w := call(t, h, "GET", "/v1/checkin/pending", ""); w.Code != 204 {
		t.Errorf("after check-in: %d %s", w.Code, w.Body)
	}
}
