// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// LAN control never creates an account controller, lease, or saved busy flag.
func TestLANBusyBelongsToBoundDesktopPresence(t *testing.T) {
	store := accountsForTest(t)
	srv := accountSocketServer(t, store)
	desk := &LoginDevice{ID: strings.Repeat("a", 32), Name: "Office", Platform: "windows"}
	phone := &LoginDevice{ID: strings.Repeat("b", 32), Name: "Phone", Platform: "ios"}
	credentials := Credentials{User: "lan-presence@example.test", Password: "test presence 1", Device: desk}
	session := seedAccountSession(t, store, srv.URL, credentials)
	credentials.Device = phone
	var second AccountSession
	accountRequest(t, srv.URL, "POST", "/api/accounts/login", "", credentials, 200, &second)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	start := func(path string, dev *LoginDevice, s AccountSession, host, capable bool) *websocket.Conn {
		t.Helper()
		ws, err := DialAuthorized(ctx, srv.URL, path, s.Token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ws.CloseNow() })
		if err := Write(ctx, ws, Message{Kind: "register", Device: &Device{ID: dev.ID, Name: dev.Name, Platform: dev.Platform, Accepts: host, LANBusy: true, Busy: true}}); err != nil {
			t.Fatal(err)
		}
		m, err := Read(ctx, ws)
		if err != nil || m.Kind != "ready" || m.LANBusySupported != capable {
			t.Fatalf("unexpected registration: %+v %v", m, err)
		}
		return ws
	}
	wait := func(busy bool) {
		t.Helper()
		for range 50 {
			var devices []Device
			accountRequest(t, srv.URL, "GET", "/api/account/devices", second.Token, nil, 200, &devices)
			for _, d := range devices {
				if d.ID == desk.ID && d.Busy == busy && d.LANBusy == busy && d.ControllerID == "" && d.Controller == nil && d.Online && d.Accepts {
					return
				}
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatalf("desktop availability did not become %v", busy)
	}
	p := start("account/presence", desk, session, false, true)
	start("account/presence", phone, second, false, false)
	start("account/host", desk, session, true, false)
	wait(false)
	set := func(busy bool) {
		t.Helper()
		if err := Write(ctx, p, Message{Kind: "lan-busy", LANBusy: busy}); err != nil {
			t.Fatal(err)
		}
		wait(busy)
	}
	set(true)
	path := "/api/account/devices/" + desk.ID
	for _, op := range []string{"/takeover", "/disconnect"} {
		accountRequest(t, srv.URL, "POST", path+op, second.Token, nil, 409, nil)
	}
	wait(true)
	set(false)
	accountRequest(t, srv.URL, "POST", path+"/takeover", second.Token, nil, 204, nil)
	set(true)
	p.CloseNow()
	wait(false)
}
