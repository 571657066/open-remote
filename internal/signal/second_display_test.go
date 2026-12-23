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
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func TestSecondDisplayRequiresForegroundBoundReceiver(t *testing.T) {
	store := accountsForTest(t)
	var handlers sync.WaitGroup
	handler := NewServer(ServerConfig{Accounts: store})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handlers.Add(1)
		defer handlers.Done()
		handler.ServeHTTP(w, r)
	}))
	t.Cleanup(func() {
		server.Close()
		handlers.Wait()
	})
	desktop := &LoginDevice{ID: strings.Repeat("a", 32), Name: "Test Mac", Platform: "macos"}
	phone := &LoginDevice{ID: strings.Repeat("b", 32), Name: "Test Android", Platform: "android"}
	other := &LoginDevice{ID: strings.Repeat("c", 32), Name: "Test iPad", Platform: "ios"}
	creds := Credentials{User: "wireless@example.test", Password: "test display pass", Device: desktop}
	hostAccount := seedAccountSession(t, store, server.URL, creds)
	var phoneAccount, otherAccount AccountSession
	creds.Device = phone
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", creds, 200, &phoneAccount)
	creds.Device = other
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", creds, 200, &otherAccount)
	// Start the socket deadline after the test accounts are ready.
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()

	dial := func(role string, account AccountSession) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, account.Token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		return conn
	}
	send := func(conn *websocket.Conn, msg Message) {
		t.Helper()
		if err := Write(ctx, conn, msg); err != nil {
			t.Fatal(err)
		}
	}
	read := func(conn *websocket.Conn, kind string) Message {
		t.Helper()
		for {
			msg, err := Read(ctx, conn)
			if err != nil {
				t.Fatalf("reading %s: %v", kind, err)
			}
			if msg.Kind == kind {
				return msg
			}
			if msg.Kind != "devices" {
				t.Fatalf("got %q, expected %s (%+v)", msg.Kind, kind, msg)
			}
		}
	}
	register := func(role string, account AccountSession, dev *LoginDevice, accepts bool) *websocket.Conn {
		t.Helper()
		conn := dial(role, account)
		send(conn, Message{Kind: "register", Device: &Device{ID: dev.ID, Name: dev.Name, Platform: dev.Platform, Accepts: accepts}})
		ready := read(conn, "ready")
		if role == "account/presence" && ready.DisplayReady != mobileDisplayPlatform(dev.Platform) {
			t.Fatalf("unexpected availability negotiation for %s", dev.Platform)
		}
		return conn
	}
	hostPresence := register("account/presence", hostAccount, desktop, false)
	phonePresence := register("account/presence", phoneAccount, phone, false)
	register("account/presence", otherAccount, other, false)
	hostRemote := register("account/host", hostAccount, desktop, true)
	start := func() *websocket.Conn {
		t.Helper()
		conn := dial("account/display", hostAccount)
		send(conn, Message{Kind: "register", Device: &Device{ID: desktop.ID}, Target: phone.ID, Profile: "uhd"})
		return conn
	}
	read(start(), "error")
	send(phonePresence, Message{Kind: "display-ready", DisplayReady: true})
	waitAvailability := func(want bool) {
		t.Helper()
		for ctx.Err() == nil {
			var devices []Device
			accountRequest(t, server.URL, "GET", "/api/account/devices", hostAccount.Token, nil, 200, &devices)
			for _, device := range devices {
				if device.ID == phone.ID && device.DisplayReady == want {
					return
				}
			}
			time.Sleep(15 * time.Millisecond)
		}
		t.Fatalf("phone availability did not become %t", want)
	}
	waitAvailability(true)

	// A regular remote session already in progress must never get taken over.
	control := dial("controller", otherAccount)
	send(control, Message{Kind: "join", Target: desktop.ID, Source: other.ID, Mode: ModeControl})
	read(control, "waiting")
	read(hostRemote, "request")
	read(start(), "error")
	control.CloseNow()
	read(hostRemote, "end")
	hostRemote.CloseNow()

	host := start()
	read(host, "ready")
	invite := read(phonePresence, "display-invite").DisplayInvite
	if invite == nil || invite.Host != desktop.ID || invite.Profile != "uhd" {
		t.Fatalf("invalid invitation: %+v", invite)
	}
	waitAvailability(false)
	join := Message{Kind: "join", Mode: ModeDisplay, DisplayID: invite.ID, Profile: invite.Profile,
		Source: phone.ID, Target: desktop.ID}
	masquerade := dial("controller", otherAccount)
	send(masquerade, join)
	read(masquerade, "error")
	newRemote := dial("controller", otherAccount)
	send(newRemote, Message{Kind: "join", Target: desktop.ID, Mode: ModeControl, Source: other.ID})
	if response := read(newRemote, "error"); response.ErrorCode != "account_host_busy" {
		t.Fatalf("ordinary remote session was not fenced: %+v", response)
	}
	viewer := dial("controller", phoneAccount)
	send(viewer, join)
	read(viewer, "waiting")
	if request := read(host, "request"); !request.Account || request.Mode != ModeDisplay {
		t.Fatalf("wireless display request has the wrong scope: %+v", request)
	}
	send(host, Message{Kind: "approval", Mode: ModeDisplay})
	read(host, "accepted")
	if accepted := read(viewer, "accepted"); accepted.Mode != ModeDisplay || accepted.Audio || accepted.Clipboard || accepted.Files {
		t.Fatalf("unexpected permissions: %+v", accepted)
	}
	send(host, Message{Kind: "offer", SDP: "v=0\r\n"})
	read(viewer, "offer")
	send(viewer, Message{Kind: "answer", SDP: "v=0\r\n"})
	read(host, "answer")
	send(phonePresence, Message{Kind: "display-ready"})
	for _, conn := range []*websocket.Conn{viewer, host} {
		for {
			message, err := Read(ctx, conn)
			if err != nil {
				if ctx.Err() != nil {
					t.Fatal("display connection did not close")
				}
				break
			}
			if message.Kind != "end" {
				t.Fatalf("unexpected message while closing: %+v", message)
			}
		}
	}
	send(phonePresence, Message{Kind: "display-ready", DisplayReady: true})
	waitAvailability(true)
	stale := dial("controller", phoneAccount)
	send(stale, join)
	read(stale, "error")
	hostPresence.CloseNow()
}
