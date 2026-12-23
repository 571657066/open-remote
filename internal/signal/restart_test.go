// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"fmt"
	"testing"
	"time"
)

func TestRestartScope(t *testing.T) {
	r := restartExchange{generation: 1, pending: true}
	for _, m := range []Message{
		{Kind: "restart-answer", Generation: 2, SDP: "v=0"},
		{Kind: "restart-answer", Generation: 1, SDP: "bad"},
		{Kind: "restart-offer", Generation: 2, SDP: "v=0"},
		{Kind: "approval", Mode: ModeControl},
	} {
		if r.forward(t.Context(), m, false, nil, nil) {
			t.Fatal(m.Kind)
		}
	}
	if r.forward(t.Context(), Message{Kind: "restart-answer", Generation: 1, SDP: "v=0"}, false, nil, func() bool { return false }) {
		t.Fatal("revoked")
	}
	if !r.pending || r.generation != 1 {
		t.Fatal("invalid message mutated state")
	}
}

func TestInitialCandidateScope(t *testing.T) {
	m := Message{Kind: "candidate", Candidate: "candidate:1 1 udp 1 192.0.2.1 1000 typ host"}
	for _, r := range []restartExchange{{}, {trickle: true, relayOnly: true}, {trickle: true, count: [2]int{64, 0}}} {
		if r.forward(t.Context(), m, false, nil, nil) {
			t.Fatal("unexpected forward")
		}
	}
	r := restartExchange{trickle: true}
	for _, v := range []string{"candidate:", m.Candidate + "\r\na=ice-pwd:x", "host"} {
		if r.forward(t.Context(), Message{Kind: "candidate", Candidate: v}, true, nil, nil) {
			t.Fatal("candidate injection")
		}
	}
	r.generation = 1
	if !r.forward(t.Context(), m, true, nil, nil) {
		t.Fatal("old candidate closed restarted session")
	}
}

func TestTrickleCandidateBurstDoesNotDropSession(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	hostID := "11111111111111111111111111111111"
	viewerID := "22222222222222222222222222222222"
	user := "burst@example.com"
	pass := "test password 001"
	hostSess := seedAccountSession(t, store, server.URL, Credentials{User: user, Password: pass, Device: &LoginDevice{ID: hostID, Name: "Host", Platform: "windows"}})
	var viewerSess AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: user, Password: pass, Device: &LoginDevice{ID: viewerID, Name: "Viewer", Platform: "macos"}}, 200, &viewerSess)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	hostWS, err := DialAuthorized(ctx, server.URL, "account/host", hostSess.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer hostWS.CloseNow()
	if err := Write(ctx, hostWS, Message{Kind: "register", Resident: true, Device: &Device{ID: hostID, Name: "Host", Platform: "windows", Accepts: true}}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, hostWS); err != nil || msg.Kind != "ready" {
		t.Fatalf("host ready: %v %+v", err, msg)
	}

	viewerWS, err := DialAuthorized(ctx, server.URL, "controller", viewerSess.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer viewerWS.CloseNow()
	if err := Write(ctx, viewerWS, Message{Kind: "join", Target: hostID, Source: viewerID, Mode: ModeControl, Profile: "balanced", Trickle: true, ICERestart: true}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, viewerWS); err != nil || msg.Kind != "waiting" {
		t.Fatalf("viewer waiting: %v %+v", err, msg)
	}
	if msg, err := Read(ctx, hostWS); err != nil || msg.Kind != "request" {
		t.Fatalf("host request: %v %+v", err, msg)
	}
	if err := Write(ctx, hostWS, Message{Kind: "approval", Mode: ModeControl, Trickle: true, ICERestart: true}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, hostWS); err != nil || msg.Kind != "accepted" || !msg.Trickle {
		t.Fatalf("host accepted: %v %+v", err, msg)
	}
	if msg, err := Read(ctx, viewerWS); err != nil || msg.Kind != "accepted" || !msg.Trickle {
		t.Fatalf("viewer accepted: %v %+v", err, msg)
	}
	if err := Write(ctx, hostWS, Message{Kind: "offer", SDP: "v=0\r\n"}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, viewerWS); err != nil || msg.Kind != "offer" {
		t.Fatalf("viewer offer: %v %+v", err, msg)
	}
	if err := Write(ctx, viewerWS, Message{Kind: "answer", SDP: "v=0\r\n"}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, hostWS); err != nil || msg.Kind != "answer" {
		t.Fatalf("host answer: %v %+v", err, msg)
	}

	// Simulate a multi-homed host flushing 20 buffered trickle candidates in a tight burst.
	const burst = 20
	for i := range burst {
		cand := fmt.Sprintf("candidate:%d 1 udp 2130706431 192.0.2.%d %d typ host", i+1, (i%200)+1, 50000+i)
		if err := Write(ctx, hostWS, Message{Kind: "candidate", Candidate: cand}); err != nil {
			t.Fatalf("send candidate %d: %v", i, err)
		}
	}
	for i := range burst {
		msg, err := Read(ctx, viewerWS)
		if err != nil {
			t.Fatalf("read candidate %d: %v", i, err)
		}
		if msg.Kind != "candidate" {
			t.Fatalf("candidate %d: got %q, want candidate (burst dropped session)", i, msg.Kind)
		}
	}
}
