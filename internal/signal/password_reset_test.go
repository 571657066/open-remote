// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestAccountPasswordReset(t *testing.T) {
	store := accountsForTest(t)
	type delivered struct{ email, code string }
	mail := make(chan delivered, 4)
	mailer := MailSenderFunc(func(_ context.Context, to, code string, _ time.Duration) error {
		mail <- delivered{to, code}
		return nil
	})
	b := &broker{
		config:         ServerConfig{Accounts: store, Mailer: mailer},
		attempts:       make(map[string]map[string]int),
		devices:        make(map[string]*liveDevice),
		watchers:       make(map[*watcher]struct{}),
		passwordChecks: make(chan struct{}, 1),
		qrRequests:     make(map[string]*qrRequest),
		captchas:       newCaptchaStore(),
		emailCodes:     newEmailCodeStore(),
		resetCodes:     newEmailCodeStore(),
		resetMailSlots: make(chan struct{}, 2),
	}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/accounts/password/reset/code", b.sendResetCode)
	mux.HandleFunc("POST /api/accounts/password/reset", b.resetAccountPassword)
	mux.HandleFunc("POST /api/accounts/register", b.accountCredentials)
	mux.HandleFunc("POST /api/accounts/login", b.accountCredentials)
	mux.HandleFunc("GET /api/account/devices", b.accountDevices)
	mux.HandleFunc("POST /api/accounts/qr/start", b.startQR)
	mux.HandleFunc("POST /api/accounts/qr/approve", b.approveQR)
	mux.HandleFunc("POST /api/accounts/qr/claim", b.claimQR)
	server := httptest.NewServer(mux)
	defer server.Close()

	const email = "recover@example.com"
	device := &LoginDevice{ID: strings.Repeat("a", 32), Name: "Mac", Platform: "macos"}
	old := Credentials{User: email, Password: "old-password", Device: device}
	signedIn := seedAccountSession(t, store, server.URL, old)
	other := seedAccountSession(t, store, server.URL, Credentials{User: "other@example.com", Password: "other-password"})
	var qr struct {
		Code string `json:"code"`
		Poll string `json:"poll"`
	}
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/start", "", qrDevice{Name: "Waiting Mac", Platform: "macos"}, 201, &qr)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/approve", signedIn.Token, qrCredentials{Code: qr.Code}, 204, nil)

	requestCode := func(email string, correctCaptcha bool, want int) int {
		t.Helper()
		challenge, answer, err := b.captchas.create(time.Now())
		if err != nil {
			t.Fatal(err)
		}
		if !correctCaptcha {
			answer = "0000"
		}
		var ticket struct{ Cooldown int }
		accountRequest(t, server.URL, "POST", "/api/accounts/password/reset/code", "", map[string]string{
			"email": email, "captchaId": challenge.ID, "captchaCode": answer,
		}, want, &ticket)
		return ticket.Cooldown
	}
	reset := func(email, code, password string, want int) {
		t.Helper()
		accountRequest(t, server.URL, "POST", "/api/accounts/password/reset", "", map[string]string{
			"email": email, "code": code, "password": password,
		}, want, nil)
	}
	waitForMailer := func() {
		t.Helper()
		deadline := time.Now().Add(2 * time.Second)
		for len(b.resetMailSlots) > 0 {
			if time.Now().After(deadline) {
				t.Fatal("mail request did not settle")
			}
			time.Sleep(time.Millisecond)
		}
	}

	requestCode(email, false, 400)
	unknown := requestCode("absent@example.com", true, 200)
	waitForMailer()
	if len(mail) != 0 {
		t.Fatal("an unregistered mailbox received a code")
	}
	if known := requestCode(" Recover@example.com ", true, 200); known != unknown || known != int(emailCodeCooldown/time.Second) {
		t.Fatalf("different cooldowns: %d and %d", known, unknown)
	}
	waitForMailer()
	var code string
	select {
	case message := <-mail:
		if message.email != email || !emailCodeRule.MatchString(message.code) {
			t.Fatal("invalid reset mail")
		}
		code = message.code
	default:
		t.Fatal("no reset mail")
	}
	requestCode(email, true, 429)
	requestCode("absent@example.com", true, 429)
	reset("absent@example.com", code, "new-password", 400)
	wrong := "123456"
	if code == wrong {
		wrong = "654321"
	}
	reset(email, wrong, "new-password", 400)
	reset(email, code, "short", 400)
	accountRequest(t, server.URL, "GET", "/api/account/devices", signedIn.Token, nil, 200, nil)
	reset(email, code, "new-password", 204)
	if events, _, err := store.readAudit(AuditQuery{Type: "password_reset", Limit: 1}); err != nil || len(events) != 1 || events[0].IP != "127.0.0.1" {
		t.Fatal("reset audit", events, err)
	}
	reset(email, code, "new-password", 400)

	accountRequest(t, server.URL, "GET", "/api/account/devices", signedIn.Token, nil, 401, nil)
	accountRequest(t, server.URL, "GET", "/api/account/devices", other.Token, nil, 200, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/qr/claim", "", qrCredentials{Code: qr.Code, Poll: qr.Poll}, 410, nil)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", old, 401, nil)
	var fresh AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: email, Password: "new-password"}, 200, &fresh)
	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", fresh.Token, nil, 200, &devices)
	if len(devices) != 1 || devices[0].ID != device.ID {
		t.Fatal("reset removed the account's device")
	}
	// Even if an account is created after a reset request was made for it,
	// that request placed no valid challenge in either code store.
	if b.emailCodes.verifyAndConsume(email, code, time.Now()) {
		t.Fatal("reset code was valid for registration")
	}
}
