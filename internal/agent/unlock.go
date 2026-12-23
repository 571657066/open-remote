// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

type peerUnlock struct {
	peer    *webrtc.PeerConnection
	request hostio.UnlockRequest
}

type unlockSession struct {
	pending           peerUnlock
	pendingUntil      time.Time
	ticket, principal string
	ticketPeer        *webrtc.PeerConnection
	ticketUntil       time.Time
	nextAttempt       time.Time
}

func (s *hostSession) handleUnlockRequest(in peerUnlock) {
	if in.peer != s.pc || s.controls.unlock == nil {
		return
	}
	now := time.Now()
	u := &s.unlock
	r := in.request
	if s.routeProbe != nil || u.pending.peer != nil && now.Before(u.pendingUntil) {
		s.sendUnlockReply(hostio.UnlockReply{ID: r.ID, Status: "busy"})
		return
	}
	if r.Action != "state" {
		if u.ticket != r.Ticket || u.principal != r.Principal || u.ticketPeer != in.peer || !now.Before(u.ticketUntil) {
			s.sendUnlockReply(hostio.UnlockReply{ID: r.ID, Status: "changed"})
			return
		}
		if now.Before(u.nextAttempt) {
			s.sendUnlockReply(hostio.UnlockReply{ID: r.ID, Status: "busy"})
			return
		}
		u.ticket = ""
		u.nextAttempt = now.Add(15 * time.Second)
	}
	u.pending = peerUnlock{peer: in.peer, request: hostio.UnlockRequest{ID: r.ID, Action: r.Action}}
	u.pendingUntil = now.Add(25 * time.Second)
	// The worker receives the request only while this approved peer is active.
	s.events.sendPeerEvent(Event{Kind: "unlock-request", UnlockRequest: &r}, in.peer, &s.activePeer)
}

func (s *hostSession) handleUnlockReply(data []byte) {
	var event struct {
		Kind   string              `json:"kind"`
		Unlock *hostio.UnlockReply `json:"unlock"`
	}
	if json.Unmarshal(data, &event) != nil || event.Kind != "unlock-result" || event.Unlock == nil ||
		!event.Unlock.Valid() || event.Unlock.Ticket != "" {
		return
	}
	u := &s.unlock
	r := *event.Unlock
	if u.pending.peer == nil || u.pending.peer != s.pc || u.pending.request.ID != r.ID || !time.Now().Before(u.pendingUntil) {
		return
	}
	if u.pending.request.Action == "state" {
		u.ticket = ""
		if r.Status == "locked" || r.Status == "unlocked" {
			var seed [16]byte
			if _, err := rand.Read(seed[:]); err != nil {
				u.pending = peerUnlock{}
				s.sendUnlockReply(hostio.UnlockReply{ID: r.ID, Status: "unavailable"})
				return
			}
			u.ticket = hex.EncodeToString(seed[:])
			u.principal, u.ticketPeer, u.ticketUntil = r.Principal, s.pc, time.Now().Add(2*time.Minute)
			r.Ticket = u.ticket
		}
	} else if r.Status == "locked" || r.Status == "unlocked" {
		return
	}
	u.pending = peerUnlock{}
	s.sendUnlockReply(r)
}

func (s *hostSession) sendUnlockReply(reply hostio.UnlockReply) {
	if dc := s.controls.unlock; dc != nil && dc.ReadyState() == webrtc.DataChannelStateOpen {
		if body, err := json.Marshal(reply); err == nil {
			_ = dc.SendText(string(body))
		}
	}
}
