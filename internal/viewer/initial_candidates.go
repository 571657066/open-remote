// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
