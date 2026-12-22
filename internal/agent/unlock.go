// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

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
