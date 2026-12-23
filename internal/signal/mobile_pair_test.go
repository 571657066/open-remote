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

func TestMobilePairSocketLoss(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	phoneID, hostID := strings.Repeat("a", 32), strings.Repeat("b", 32)
	creds := Credentials{User: "pair@example.com", Password: "example-password", Device: &LoginDevice{ID: phoneID, Name: "mobile", Platform: "android"}}
	phone := seedAccountSession(t, store, server.URL, creds)
	creds.Device = &LoginDevice{ID: hostID, Name: "desktop", Platform: "macos"}
	var host AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", creds, 200, &host)
	ctx, cancel := context.WithTimeout(t.Context(), 7*time.Second)
	defer cancel()
	send := func(c *websocket.Conn, m Message) {
		t.Helper()
		if err := Write(ctx, c, m); err != nil {
			t.Fatal(err)
		}
	}
	open := func(role, token string, m Message) *websocket.Conn {
		t.Helper()
		ws, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { ws.CloseNow() })
		send(ws, m)
		return ws
	}
	h := open("account/host", host.Token, Message{Kind: "register", Device: &Device{ID: hostID, Name: "desktop", Platform: "macos", Accepts: true}})
	readAssistSignal(t, ctx, h, "ready")
	join := Message{Kind: "join", Source: phoneID, Target: hostID, Mode: ModeControl, Handoff: true, ICERestart: true}
	v := open("controller", phone.Token, join)
	readAssistSignal(t, ctx, h, "request")
	readAssistSignal(t, ctx, v, "waiting")
	send(h, Message{Kind: "approval", Mode: ModeView, ICERestart: true, Handoff: true})
	a := readAssistSignal(t, ctx, v, "accepted")
	if a.ResumeID == "" || !a.Handoff || readAssistSignal(t, ctx, h, "accepted").ResumeID != "" {
		t.Fatal("ticket scope")
	}
	send(h, Message{Kind: "offer", SDP: "v=0"})
	readAssistSignal(t, ctx, v, "offer")
	send(v, Message{Kind: "answer", SDP: "v=0"})
	readAssistSignal(t, ctx, h, "answer")
	join.ResumeID = a.ResumeID
	reject := func(token string, m Message) {
		t.Helper()
		other := open("controller", token, m)
		if _, err := Read(ctx, other); err == nil || ctx.Err() != nil {
			t.Fatal("replacement was not rejected promptly")
		}
	}
	reject(phone.Token, join) // no escalation after a view-only approval
	join.Mode = ModeView
	reject(host.Token, join)
	bad := join
	bad.Target = phoneID
	reject(phone.Token, bad)
	bad = join
	bad.Generation = 9
	reject(phone.Token, bad)
	v.CloseNow()
	next := open("controller", phone.Token, join)
	readAssistSignal(t, ctx, next, "resumed")
	send(next, Message{Kind: "restart-offer", Generation: 1, SDP: "v=0"})
	readAssistSignal(t, ctx, h, "restart-offer")
	send(h, Message{Kind: "restart-answer", Generation: 1, SDP: "v=0"})
	readAssistSignal(t, ctx, next, "restart-answer")
	reject(phone.Token, join) // stale generation
	send(next, Message{Kind: "end"})
	readAssistSignal(t, ctx, h, "end")
	h.CloseNow()
}
