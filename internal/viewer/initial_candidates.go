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
	"net"
	"strings"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/webrtc/v4"
)

// Pion starts checks from SetRemoteDescription, before the answer is written.
// The first write to each TURN peer can synchronously create a permission on
// the ICE task loop. Feed the offer's candidates locally after signaling the
// answer so the host can start checking even while those writes are pending.
// There is no wire change. Only split the single bundled transport we produce.
type initialCandidates struct {
	first, other []webrtc.ICECandidateInit
	due          <-chan time.Time
}

func splitInitialOffer(raw string, networks []net.Addr) (string, initialCandidates) {
	var plan initialCandidates
	var kept strings.Builder
	var bundle, mid string
	media := 0
	for line := range strings.SplitAfterSeq(raw, "\n") {
		attr := strings.TrimRight(line, "\r\n")
		switch {
		case strings.HasPrefix(attr, "a=group:BUNDLE "):
			if bundle != "" || media != 0 {
				return raw, initialCandidates{}
			}
			bundle, _, _ = strings.Cut(strings.TrimPrefix(attr, "a=group:BUNDLE "), " ")
		case strings.HasPrefix(attr, "m="):
			media++
		case strings.HasPrefix(attr, "a=mid:") && media == 1:
			mid = strings.TrimPrefix(attr, "a=mid:")
		case strings.HasPrefix(attr, "a=candidate:"):
			if media != 1 {
				return raw, initialCandidates{}
			}
			c, err := ice.UnmarshalCandidate(strings.TrimPrefix(attr, "a=candidate:"))
			if err != nil {
				return raw, initialCandidates{}
			}
			item := webrtc.ICECandidateInit{Candidate: strings.TrimPrefix(attr, "a=")}
			ip := net.ParseIP(c.Address())
			if c.Type() == ice.CandidateTypeHost && ip.IsPrivate() && !onLink(ip, networks) {
				plan.other = append(plan.other, item)
			} else {
				plan.first = append(plan.first, item)
			}
			continue
		case attr == "a=end-of-candidates" && media == 1:
			continue
		}
		kept.WriteString(line)
	}
	if bundle == "" || mid != bundle || len(plan.first)+len(plan.other) == 0 {
		return raw, initialCandidates{}
	}
	// A routed private LAN or VPN may be the only way to reach this host.
	if len(plan.first) == 0 {
		plan.first, plan.other = plan.other, nil
	}
	return kept.String(), plan
}

func onLink(ip net.IP, networks []net.Addr) bool {
	for _, a := range networks {
		if subnet, ok := a.(*net.IPNet); ok && subnet.Contains(ip) {
			return true
		}
	}
	return false
}

// Run on the session loop, never from a timer goroutine. A restart discards
// the pending batch before installing a new generation of ICE credentials.
func (p *initialCandidates) apply(pc *webrtc.PeerConnection, relayOnly bool) error {
	for _, c := range p.first {
		if err := pc.AddICECandidate(c); err != nil {
			return err
		}
	}
	p.first, p.other, p.due = p.other, nil, nil
	if len(p.first) > 0 {
		// Pion retries every 200 ms. On a relay the first inbound check
		// can arrive before permission exists. Allow one retry and its
		// nomination to finish before probing unrelated private addresses.
		delay := 200 * time.Millisecond
		if relayOnly {
			delay = 450 * time.Millisecond
		}
		p.due = time.After(delay)
	}
	return nil
}
