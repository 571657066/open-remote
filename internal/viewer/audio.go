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

package viewer

import (
	"errors"
	"net"
	"time"

	"github.com/pion/rtp"
	"github.com/pion/webrtc/v4"
)

const (
	audioReorderWait  = 40 * time.Millisecond
	audioReorderLimit = 8
)

// Opus RTP carries one complete Opus packet per payload. Forward in-order
// packets immediately and start a short deadline only when a gap appears.
func receiveOpus(track *webrtc.TrackRemote, output func([]byte)) {
	emit := func(data []byte) {
		if len(data) > 0 && len(data) <= 2048 {
			output(data)
		}
	}
	var reorder audioReorder
	var deadline time.Time
	for {
		if deadline != reorder.deadline {
			deadline = reorder.deadline
			if track.SetReadDeadline(deadline) != nil {
				return
			}
		}
		packet, _, err := track.ReadRTP()
		if err != nil {
			var timeout net.Error
			if deadline.IsZero() || !errors.As(err, &timeout) || !timeout.Timeout() {
				return
			}
			reorder.release(emit)
			continue
		}
		reorder.push(packet, time.Now(), emit)
	}
}

type audioReorder struct {
	started  bool
	next     uint16
	deadline time.Time
	pending  map[uint16][]byte
}

func (a *audioReorder) push(packet *rtp.Packet, now time.Time, emit func([]byte)) {
	if !a.deadline.IsZero() && !now.Before(a.deadline) {
		a.release(emit)
	}
	seq := packet.SequenceNumber
	if !a.started {
		a.started, a.next = true, seq
	}
	switch offset := int16(seq - a.next); {
	case offset < 0:
		// Late or duplicate packet, including across sequence wrap.
		return
	case offset == 0:
		a.next++
		emit(packet.Payload)
		a.drain(emit)
	default:
		if a.pending == nil {
			a.pending = make(map[uint16][]byte, audioReorderLimit)
		}
		a.pending[seq] = packet.Payload
		if a.deadline.IsZero() {
			a.deadline = now.Add(audioReorderWait)
		}
		if len(a.pending) >= audioReorderLimit {
			a.release(emit)
		}
	}
}

func (a *audioReorder) drain(emit func([]byte)) {
	for data, ok := a.pending[a.next]; ok; data, ok = a.pending[a.next] {
		delete(a.pending, a.next)
		a.next++
		emit(data)
	}
	if len(a.pending) == 0 {
		a.deadline = time.Time{}
	}
}

// Skip missing packets and release the queued audio in sequence order.
func (a *audioReorder) release(emit func([]byte)) {
	for len(a.pending) > 0 {
		nearest := ^uint16(0)
		for seq := range a.pending {
			nearest = min(nearest, seq-a.next)
		}
		a.next += nearest
		a.drain(emit)
	}
}
