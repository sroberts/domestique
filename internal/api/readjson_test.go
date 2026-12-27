package api

import (
	"net/http/httptest"
	"strings"
	"testing"
)

// A cross-site page can send a form or text/plain body without a CORS
// preflight; JSON bodies must say they are JSON.
func TestJSONBodiesMustSayTheyAreJSON(t *testing.T) {
	_, _, h := testAPI(t)
	ride := `{"name":"Spin","kind":"indoor","duration_min":60}`
	send := func(method, path, ct, body string) (int, string) {
		t.Helper()
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		if ct != "" {
			r.Header.Set("Content-Type", ct)
		}
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code, w.Body.String()
	}
	for _, c := range []struct {
		name, method, path, ct, body string
		code                         int
		want, never                  string
	}{
		{"text/plain", "PUT", "/v1/ride-plans/2026-12-02", "text/plain", ride, 415, "Content-Type: application/json", ""},
		{"form", "POST", "/v1/ride-plans/2026-12-02/move", "application/x-www-form-urlencoded", `{"to":"2026-12-03"}`, 415, "application/json", ""},
		{"multipart", "PUT", "/v1/goal", "multipart/form-data; boundary=x", `{}`, 415, "application/json", ""},
		{"no content type", "PUT", "/v1/ride-plans/2026-12-02", "", ride, 415, "application/json", ""},
		{"heart rate as text", "POST", "/v1/hr", "text/plain", `{"samples":[]}`, 415, "application/json", ""},
		{"band frames as text", "POST", "/v1/band/frames", "text/plain", `{"gen":4,"frames":["AA=="]}`, 415, "application/json", ""},
		{"json with charset", "PUT", "/v1/ride-plans/2026-12-02", "application/json; charset=utf-8", ride, 200, `"Spin"`, ""},
		{"a +json type", "PUT", "/v1/ride-plans/2026-12-03", "application/merge-patch+json", ride, 200, `"Spin"`, ""},
		{"broken JSON", "PUT", "/v1/ride-plans/2026-12-02", "application/json", `{"name":`, 400, "body is not valid JSON", "unexpected"},
		{"wrong type", "PUT", "/v1/ride-plans/2026-12-02", "application/json", `{"name":"Spin","kind":"indoor","duration_min":"an hour"}`, 400, `wrong type for \"duration_min\"`, "int"},
		{"empty", "PUT", "/v1/ride-plans/2026-12-02", "application/json", ``, 400, "body is empty", "EOF"},
		{"too large", "PUT", "/v1/ride-plans/2026-12-02", "application/json", `{"notes":"` + strings.Repeat("x", 1<<20) + `"}`, 413, "body too large", ""},
	} {
		code, body := send(c.method, c.path, c.ct, c.body)
		if code != c.code || !strings.Contains(body, c.want) || (c.never != "" && strings.Contains(body, c.never)) {
			t.Errorf("%s: %d %s", c.name, code, body)
		}
	}
}
