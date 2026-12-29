// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

package signal

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func fnosLoginRequest(h http.Handler, body string, viaUnix bool, mutate func(*http.Request)) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, "/api/accounts/fnos-login", bytes.NewBufferString(body))
	req.RemoteAddr = "127.0.0.1:54321"
	if viaUnix {
		req = req.WithContext(context.WithValue(req.Context(), gatewayUnixContextKey{}, true))
		req.Header.Set("X-Trim-Userid", "1000")
		req.Header.Set("X-Trim-Username", "yczm")
	}
	if mutate != nil {
		mutate(req)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestFnOSLoginViaUnixSocket(t *testing.T) {
	store, err := OpenAccounts(filepath.Join(t.TempDir(), "accounts"))
	if err != nil {
		t.Fatal(err)
	}
	h := NewServer(ServerConfig{Accounts: store, DisableEmailRegistration: true})

	dev1 := strings.Repeat("a", 32)
	dev2 := strings.Repeat("b", 32)
	body1 := `{"device":{"id":"` + dev1 + `","name":"PC-一","platform":"windows"}}`

	// Non-Unix connection with spoofed X-Trim headers must be rejected (404).
	rec := fnosLoginRequest(h, body1, false, nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("non-unix spoof status = %d, want 404", rec.Code)
	}

	// Real gateway Unix socket login creates account and returns session.
	rec = fnosLoginRequest(h, body1, true, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("fnos login status = %d, body=%s", rec.Code, rec.Body.String())
	}
	var sess AccountSession
	if err := json.Unmarshal(rec.Body.Bytes(), &sess); err != nil {
		t.Fatal(err)
	}
	if !tokenRule.MatchString(sess.Token) || !validEmail(sess.User) || !strings.HasPrefix(sess.User, "fnos-1000@") {
		t.Fatalf("unexpected session: %+v", sess)
	}
	id, ok := store.authenticate("Bearer " + sess.Token)
	if !ok || id.User != sess.User {
		t.Fatalf("authenticate failed for fnos session")
	}

	// Session works against normal account APIs and binds device 1.
	req := httptest.NewRequest(http.MethodGet, "/api/account/devices", nil)
	req.Header.Set("Authorization", "Bearer "+sess.Token)
	drec := httptest.NewRecorder()
	h.ServeHTTP(drec, req)
	if drec.Code != http.StatusOK || !strings.Contains(drec.Body.String(), "PC-一") {
		t.Fatalf("account devices status=%d body=%s", drec.Code, drec.Body.String())
	}

	// Second device with same fnOS UID shares the same OpenRemote account.
	body2 := `{"device":{"id":"` + dev2 + `","name":"PC-二","platform":"windows"}}`
	rec2 := fnosLoginRequest(h, body2, true, nil)
	if rec2.Code != http.StatusOK {
		t.Fatalf("second device login status=%d body=%s", rec2.Code, rec2.Body.String())
	}
	var sess2 AccountSession
	_ = json.Unmarshal(rec2.Body.Bytes(), &sess2)
	if sess2.User != sess.User {
		t.Fatalf("same fnOS UID got different account users: %s vs %s", sess.User, sess2.User)
	}
	req2 := httptest.NewRequest(http.MethodGet, "/api/account/devices", nil)
	req2.Header.Set("Authorization", "Bearer "+sess2.Token)
	drec2 := httptest.NewRecorder()
	h.ServeHTTP(drec2, req2)
	if drec2.Code != http.StatusOK || !strings.Contains(drec2.Body.String(), "PC-一") || !strings.Contains(drec2.Body.String(), "PC-二") {
		t.Fatalf("expected both devices bound, status=%d body=%s", drec2.Code, drec2.Body.String())
	}

	// Simulate 2FA enable / revoke-all-sessions rotating SessionVersion: next login must still succeed.
	uidUser := sess.User
	if err := store.updateRecord(uidUser, func(r *credentialRecord) error {
		r.SessionVersion = "rotated-version-123"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	rec3 := fnosLoginRequest(h, `{}`, true, nil)
	if rec3.Code != http.StatusOK {
		t.Fatalf("login after SessionVersion rotation status=%d body=%s", rec3.Code, rec3.Body.String())
	}

	// Gateway-only accounts cannot be logged into with password endpoint.
	passBody := `{"user":"` + sess.User + `","password":"any-password-123"}`
	preq := httptest.NewRequest(http.MethodPost, "/api/accounts/login", bytes.NewBufferString(passBody))
	preq.RemoteAddr = "127.0.0.1:54322"
	prec := httptest.NewRecorder()
	h.ServeHTTP(prec, preq)
	if prec.Code != http.StatusUnauthorized {
		t.Fatalf("password login on gateway account status=%d, want 401", prec.Code)
	}
}

func TestFnOSLoginRejectsBadHeaders(t *testing.T) {
	store, err := OpenAccounts(filepath.Join(t.TempDir(), "accounts"))
	if err != nil {
		t.Fatal(err)
	}
	h := NewServer(ServerConfig{Accounts: store, DisableEmailRegistration: true})

	cases := []struct {
		name   string
		mutate func(*http.Request)
	}{
		{"missing uid", func(r *http.Request) { r.Header.Del("X-Trim-Userid") }},
		{"non numeric uid", func(r *http.Request) { r.Header.Set("X-Trim-Userid", "abc") }},
		{"comma joined uid", func(r *http.Request) { r.Header.Set("X-Trim-Userid", "1000, 1001") }},
		{"multiple uid headers", func(r *http.Request) { r.Header.Add("X-Trim-Userid", "1001") }},
		{"negative uid", func(r *http.Request) { r.Header.Set("X-Trim-Userid", "-1") }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := fnosLoginRequest(h, `{}`, true, tc.mutate)
			if rec.Code != http.StatusNotFound {
				t.Fatalf("status=%d, want 404", rec.Code)
			}
		})
	}
}

func TestEmailRegistrationDisabledByConfig(t *testing.T) {
	store, err := OpenAccounts(filepath.Join(t.TempDir(), "accounts"))
	if err != nil {
		t.Fatal(err)
	}
	h := NewServer(ServerConfig{Accounts: store, DisableEmailRegistration: true})
	for _, path := range []string{
		"/api/accounts/register",
		"/api/accounts/register/code",
		"/api/accounts/password/reset/code",
		"/api/accounts/password/reset",
	} {
		req := httptest.NewRequest(http.MethodPost, path, bytes.NewBufferString(`{}`))
		req.RemoteAddr = "127.0.0.1:54330"
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusForbidden {
			t.Fatalf("%s status=%d, want 403", path, rec.Code)
		}
	}
}


func TestFnOSLoginReclaimsSquattedKey(t *testing.T) {
	store, err := OpenAccounts(filepath.Join(t.TempDir(), "accounts"))
	if err != nil { t.Fatal(err) }
	// Simulate someone pre-registering the deterministic internal key before upgrade.
	if err := store.Register(Credentials{User: "fnos-1005@fnos.local", Password: "squat-pass-123"}); err != nil { t.Fatal(err) }
	h := NewServer(ServerConfig{Accounts: store, DisableEmailRegistration: true})

	req := httptest.NewRequest(http.MethodPost, "/api/accounts/fnos-login", bytes.NewBufferString("{}"))
	req.RemoteAddr = "127.0.0.1:54340"
	req = req.WithContext(context.WithValue(req.Context(), gatewayUnixContextKey{}, true))
	req.Header.Set("X-Trim-Userid", "1005")
	req.Header.Set("X-Trim-Username", "realuser")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK { t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String()) }
	var sess AccountSession
	_ = json.Unmarshal(rec.Body.Bytes(), &sess)

	// Squatter's old password must no longer work via password endpoint.
	preq := httptest.NewRequest(http.MethodPost, "/api/accounts/login", bytes.NewBufferString(`{"user":"fnos-1005@fnos.local","password":"squat-pass-123"}`))
	preq.RemoteAddr = "127.0.0.1:54341"
	prec := httptest.NewRecorder()
	h.ServeHTTP(prec, preq)
	if prec.Code != http.StatusUnauthorized { t.Fatalf("squatter password login status=%d, want 401", prec.Code) }
}
