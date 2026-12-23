// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
