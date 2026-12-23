// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"github.com/coder/websocket"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestStaleAccountViewer(t *testing.T) {
	id := identity{User: "owner", key: "session", Device: strings.Repeat("a", 32)}
	req := joinRequest{mode: ModeControl, source: id.Device}
	pair := &accountPair{owner: id, mode: req.mode}
	for _, other := range []identity{{}, {User: id.User, key: "different", Device: id.Device}, {User: id.User, key: id.key, Device: "other"}, {User: "other", key: id.key, Device: id.Device}} {
		if pair.matches(other, req) {
			t.Fatal("wrong identity accepted")
		}
	}
	if pair.matches(id, joinRequest{mode: ModeView, source: id.Device}) || pair.matches(id, joinRequest{mode: req.mode, source: "forged"}) {
		t.Fatal("wrong mode or source accepted")
	}
	// A real websocket with a silent reader models a half-open TCP path.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, responsive := range []bool{true, false} {
		ready := make(chan *websocket.Conn, 1)
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			ws, err := websocket.Accept(w, r, nil)
			if err != nil {
				t.Error(err)
				return
			}
			ready <- ws
			defer ws.CloseNow()
			_, _, _ = ws.Read(ctx)
		}))
		defer server.Close()
		client, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(server.URL, "http"), nil)
		if err != nil {
			t.Fatal(err)
		}
		defer client.CloseNow()
		if responsive {
			client.CloseRead(ctx)
		}
		pair.viewer = &peer{ws: <-ready}
		b := broker{devices: map[string]*liveDevice{id.User + "/target" + hostKeySuffix: {busy: true, replacement: pair}}}
		if !b.retrySameController(ctx, id, "target", req) {
			t.Fatalf("same controller must be allowed to retry")
		}
		if responsive {
			if err := pair.viewer.ws.Ping(ctx); err != nil {
				t.Fatal("active peer was evicted", err)
			}
		} else if _, _, err := client.Read(ctx); err == nil || ctx.Err() != nil {
			t.Fatal("stale peer not closed", err)
		}
	}
}

func TestBoundPresenceHandoffAndActiveViewer(t *testing.T) {
	store := accountsForTest(t)
	// net/http does not wait for upgraded sockets. Let presence teardown
	// persist last-seen before the account store's TempDir is removed.
	var handlers sync.WaitGroup
	handler := NewServer(ServerConfig{Accounts: store})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handlers.Add(1)
		defer handlers.Done()
		handler.ServeHTTP(w, r)
	}))
	t.Cleanup(func() { server.Close(); handlers.Wait() })
	phone := Device{ID: strings.Repeat("c", 32), Name: "Phone", Platform: "android"}
	mac := Device{ID: strings.Repeat("d", 32), Name: "Desktop", Platform: "macos", Accepts: true}
	creds := Credentials{User: "handoff@example.com", Password: "handoff test 123", Device: &LoginDevice{ID: phone.ID, Name: phone.Name, Platform: phone.Platform}}
	user := seedAccountSession(t, store, server.URL, creds)
	creds.Device = &LoginDevice{ID: mac.ID, Name: mac.Name, Platform: mac.Platform}
	var desktop AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", creds, 200, &desktop)
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	open := func(role, token string, msg Message) *websocket.Conn {
		t.Helper()
		ws, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ws.CloseNow() })
		if err = Write(ctx, ws, msg); err != nil {
			t.Fatal(err)
		}
		return ws
	}
	reg := Message{Kind: "register", Device: &phone}
	old := open("account/presence", user.Token, reg)
	readAssistSignal(t, ctx, old, "ready")
	reg.ReplacePresence = true
	unauthorized := open("account/presence", desktop.Token, reg)
	readAssistSignal(t, ctx, unauthorized, "error")
	next := open("account/presence", user.Token, reg)
	readAssistSignal(t, ctx, next, "ready")
	if err := readUntilClosed(ctx, old); err != nil {
		t.Fatal(err)
	}
	// The controller joins while only the directory registration is present.
	reporter := mac
	reporter.Accepts = false
	directory := open("account/presence", desktop.Token, Message{Kind: "register", Device: &reporter})
	readAssistSignal(t, ctx, directory, "ready")
	var before []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", user.Token, nil, 200, &before)
	for _, d := range before {
		if d.ID == mac.ID && (!d.Online || d.Accepts) {
			t.Fatal("directory registration advertised desktop control")
		}
	}
	v := open("controller", user.Token, Message{Kind: "join", Source: phone.ID, Target: mac.ID, Mode: ModeControl, ICERestart: true})
	h := open("account/host", desktop.Token, Message{Kind: "register", Device: &mac})
	readAssistSignal(t, ctx, h, "ready")
	readAssistSignal(t, ctx, h, "request")
	readAssistSignal(t, ctx, v, "waiting")
	send := func(c *websocket.Conn, msg Message) {
		if err := Write(ctx, c, msg); err != nil {
			t.Fatal(err)
		}
	}
	send(h, Message{Kind: "approval", Mode: ModeControl})
	readAssistSignal(t, ctx, v, "accepted")
	readAssistSignal(t, ctx, h, "accepted")
	send(h, Message{Kind: "offer", SDP: "v=0"})
	readAssistSignal(t, ctx, v, "offer")
	send(v, Message{Kind: "answer", SDP: "v=0"})
	readAssistSignal(t, ctx, h, "answer")
	// A watcher observes both pairing and presence loss before we query status.
	watcher := open("account/events", "", Message{Kind: "auth", Token: desktop.Token})
	readAssistSignal(t, ctx, watcher, "ready")
	next.CloseNow()
	readAssistSignal(t, ctx, watcher, "devices")
	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", desktop.Token, nil, 200, &devices)
	for _, d := range devices {
		if d.ID == phone.ID {
			if !d.Online || d.Accepts || d.Tools || d.FilesOnline || d.DisplayReady {
				t.Fatalf("wrong controller status: %+v", d)
			}
			return
		}
	}
	t.Fatal("phone missing")
}
