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
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

func TestNoDirectPathIsNamed(t *testing.T) {
	defer func(d time.Duration) { directTimeout = d }(directTimeout)
	directTimeout = 400 * time.Millisecond
	for _, test := range []struct {
		name, version      string
		relayOff, connects bool
		named              bool
	}{
		{"unreachable", "0.3.1", true, false, true},
		{"connected", "0.3.1", true, true, false},
		{"old host stays silent", "0.2.5", true, false, false},
		{"relay available", "0.3.1", false, false, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			store := accountsForTest(t)
			handler := NewServer(ServerConfig{Accounts: store, RelayDisabled: test.relayOff})
			var handlers sync.WaitGroup
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				handlers.Add(1)
				defer handlers.Done()
				handler.ServeHTTP(w, r)
			}))
			t.Cleanup(func() { server.Close(); handlers.Wait() })
			ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
			defer cancel()
			credentials := Credentials{User: "path-test@example.com", Password: "test password 001"}
			phone := seedAccountSession(t, store, server.URL, credentials)
			var desktop AccountSession
			accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: credentials.User, Password: credentials.Password, Device: &sigproto.LoginDevice{ID: strings.Repeat("b", 32), Name: "Desktop", Platform: "windows"}}, 200, &desktop)
			dial := func(role, token string) *websocket.Conn {
				conn, err := DialAuthorized(ctx, server.URL, role, token)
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
				msg, err := Read(ctx, conn)
				if err != nil || msg.Kind != kind {
					t.Fatalf("got %+v, expected %q: %v", msg, kind, err)
				}
				return msg
			}
			phoneDevice := Device{ID: strings.Repeat("a", 32), Name: "Phone", Platform: "ios"}
			hostDevice := Device{ID: strings.Repeat("b", 32), Name: "Desktop", Platform: "windows", Accepts: true, AppVersion: test.version}
			presence := dial("account/presence", phone.Token)
			send(presence, Message{Kind: "register", Device: &phoneDevice})
			read(presence, "ready")
			// Only the app's own presence reports a version the server trusts.
			desktopPresence := dial("account/presence", desktop.Token)
			appDevice := hostDevice
			appDevice.Accepts = false
			send(desktopPresence, Message{Kind: "register", Device: &appDevice})
			read(desktopPresence, "ready")
			host := dial("account/host", desktop.Token)
			send(host, Message{Kind: "register", Device: &hostDevice})
			read(host, "ready")
			viewer := dial("controller", phone.Token)
			send(viewer, Message{Kind: "join", Target: hostDevice.ID, Source: phoneDevice.ID, Mode: ModeControl})
			read(viewer, "waiting")
			read(host, "request")
			send(host, Message{Kind: "approval", Mode: ModeControl})
			read(host, "accepted")
			read(viewer, "accepted")
			send(host, Message{Kind: "offer", SDP: "v=0"})
			read(viewer, "offer")
			send(viewer, Message{Kind: "answer", SDP: "v=0"})
			read(host, "answer")
			if test.connects {
				send(host, Message{Kind: "path-report", PathReport: &sigproto.PathReport{Path: "wan"}})
			}
			if !test.named {
				time.Sleep(3 * directTimeout)
				send(host, Message{Kind: "end", ErrorCode: sigproto.ErrHostClosed})
			}
			end := read(viewer, "end")
			if got := end.ErrorCode == sigproto.ErrHostFailed && end.Error == sigproto.DirectOnlyFailure; got != test.named {
				t.Fatalf("unexpected end: %+v", end)
			}
		})
	}
}
