// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"strings"
)

// Scoped to the approved pair. The host is the sole offerer, including
// when both endpoints observe the same network change.
type restartExchange struct {
	trickle, relayOnly bool
	count              [2]int
	generation         uint64
	pending            bool
}

func (r *restartExchange) forward(ctx context.Context, m Message, host bool, to *peer, valid func() bool) bool {
	if valid != nil && !valid() {
		return false
	}
	out := Message{Kind: m.Kind}
	switch {
	case m.Kind == "candidate" && r.trickle:
		if r.generation != 0 {
			return true
		} // delayed before a restart or socket swap
		direction := 0
		if host {
			direction = 1
		}
		r.count[direction]++
		if r.count[direction] > 64 || m.Generation != 0 || len(m.Candidate) > 1024 || !strings.HasPrefix(m.Candidate, "candidate:") || strings.ContainsAny(m.Candidate, "\r\n\x00") {
			return false
		}
		fields := strings.Fields(m.Candidate)
		if len(fields) < 8 || fields[6] != "typ" || r.relayOnly && fields[7] != "relay" {
			return false
		}
		out.Candidate = m.Candidate
	case !host && m.Kind == "restart-request":
		if r.pending || m.Generation != r.generation {
			return true
		}
		out.Generation = r.generation
	case host && m.Kind == "restart-offer" && !r.pending && m.Generation == r.generation+1,
		!host && m.Kind == "restart-answer" && r.pending && m.Generation == r.generation:
		if !strings.HasPrefix(m.SDP, "v=0") || len(m.SDP) > 48<<10 {
			return false
		}
		r.generation, r.pending = m.Generation, host
		out.Generation, out.SDP = m.Generation, m.SDP
	default:
		return false
	}
	return to.send(ctx, out) == nil
}
