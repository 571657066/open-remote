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
