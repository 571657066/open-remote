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
	"time"

	"github.com/pepedd864/open-remote/internal/agent/gcc"
	"github.com/pion/interceptor"
	"github.com/pion/rtp"
)

// Padding uses the active video sequence space and the same TWCC writer as
// media. Save the entire train's cost first, without charging the next GOP
// or granting a faster media rate. Audio and repairs keep priority.
const probePadBytes = 240
const probePadCost = 12 + probePadBytes + senderPacketExtra

type pathPadding struct {
	paused            bool
	stream            *senderStream
	header            rtp.Header
	last, start       time.Time
	count, sent, rate int
	saved             float64
}

// Padding consumes video sequence numbers. A train sent while ICE is
// restarting would leave a hole ahead of the first picture on the new path.
// Forget the old probe and wait for fresh media before probing again.
func (p *senderPacer) pausePadding(paused bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.padding = pathPadding{paused: paused}
}

func (p *senderPacer) takePadding(now time.Time, retry *time.Duration) (senderPacket, bool) {
	q := &p.padding
	if q.paused || p.quietProbe && !p.relayRecovery {
		return senderPacket{}, false
	}
	if q.stream == nil || q.stream.writer == nil {
		return senderPacket{}, false
	}
	gentleRelay := p.relayRecovery || p.relayPath.Load() && p.rate >= 2_000_000
	offer := p.rate * 17 / 10
	if gentleRelay {
		if p.rate < 2_000_000 {
			offer = p.rate * 135 / 100
		} else {
			offer = p.rate * 115 / 100
		}
	}
	if q.count == 0 {
		interval := senderProbeInterval
		if p.rate >= 800000 && p.rate < 60000000 {
			interval = 200 * time.Millisecond
		}
		if gentleRelay {
			if p.relayRecovery && p.rate >= 2_000_000 {
				// Recovery probing uses a 4 s proofWindow; keep probes 2 s apart.
				interval = 2 * time.Second
			} else {
				// Non-recovering relay proofWindow is 1.5 s; probe every 1 s so
				// quiet relay sessions above 2 Mbps do not expire back to PathStart.
				interval = time.Second
			}
		}
		if now.Sub(q.last) < interval {
			return senderPacket{}, false
		}
		q.last = now
		q.rate = offer
		durationMS := 12
		maxCount := 384
		if gentleRelay {
			if p.rate < 2_000_000 {
				durationMS = 20
				maxCount = 24
			} else {
				durationMS = 24
				maxCount = 32
			}
		} else if p.rate >= 12000000 {
			durationMS = 6
		}
		q.count = min(maxCount, max(10, q.rate*durationMS/(1000*8*probePadCost)))
		q.sent, q.saved, q.start = 0, 0, time.Time{}
	}
	saveLimit := 150 * time.Millisecond
	if p.rate > 0 {
		// Low rates (e.g. PathStart, loss floor, or relay recovery) need >150 ms
		// to save a prepaid padding train from the ~15% video slack.
		need := time.Duration(int64(q.count*probePadCost) * 8 * int64(time.Second) / int64(max(1, p.rate/8)))
		saveLimit = min(1200*time.Millisecond, max(saveLimit, need+150*time.Millisecond))
	}
	if offer < q.rate || q.start.IsZero() && now.Sub(q.last) > saveLimit {
		q.count, q.sent = 0, 0
		return senderPacket{}, false
	}
	if q.start.IsZero() {
		cost := float64(q.count * probePadCost)
		saved := min(max(0, p.credit), cost-q.saved)
		p.credit -= saved
		q.saved += saved
		if q.saved < cost {
			return senderPacket{}, false
		}
		q.start = now
	}
	sched := time.Duration(q.sent*probePadCost*8) * time.Second / time.Duration(q.rate)
	if wait := sched - now.Sub(q.start); wait > 0 {
		if retry != nil {
			*retry = wait
		}
		return senderPacket{}, false
	}
	if q.sent > 0 && now.Sub(q.start) > sched+4*time.Millisecond {
		// Preempted mid-flight by audio/RTX; abort rather than emitting a split train
		// whose inflated inter-arrival span triggers bogus probeCuts.
		q.count, q.sent = 0, 0
		return senderPacket{}, false
	}
	h := q.header
	h.SequenceNumber = q.stream.next
	q.stream.next++
	q.sent++
	if q.sent == q.count {
		q.count = 0
	}
	// Pion SRTP serializes padding from the header's explicit byte count.
	// Mark as original so Pion's NACK responder caches padding packets and
	// a dropped padding packet on lossy direct links can be repaired instead
	// of stalling viewer assembly into a PLI storm.
	h.PaddingSize = probePadBytes
	return senderPacket{stream: q.stream, header: h, attrs: interceptor.Attributes{gcc.ProbeAttribute{}: true, senderOriginalKey{}: true}}, true
}
