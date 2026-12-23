// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"crypto/sha256"
	"encoding/hex"
	"math"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// Older hosts report both components separately. Their send value already
// contains the same estimated pacer queue; only use it when both are present
// and positive, as their legacy JSON omits zero and cannot distinguish it
// from missing. Versioned hosts explicitly report validity via the pointer.
func senderIntervalFromQuality(q hostio.QualityMessage) *float64 {
	valid := func(v float64) bool { return !math.IsNaN(v) && !math.IsInf(v, 0) && v >= 0 && v < 10000 }
	if q.SenderIntervalVersion != 0 {
		if q.SenderIntervalVersion != 1 {
			return nil
		}
		if q.SenderIntervalMs != nil && valid(*q.SenderIntervalMs) {
			return q.SenderIntervalMs
		}
		return nil
	}
	if q.EncodeMs <= 0 || q.SendMs <= 0 || !valid(q.EncodeMs) || !valid(q.SendMs) {
		return nil
	}
	result := q.EncodeMs + q.SendMs
	if !valid(result) {
		return nil
	}
	return &result
}

func selectedRoute(pc *webrtc.PeerConnection) Event {
	event := Event{Kind: "route"}
	ice := pc.SCTP().Transport().ICETransport()
	pair, err := ice.GetSelectedCandidatePair()
	if err == nil && pair != nil && pair.Local != nil && pair.Remote != nil {
		event.Route = "direct"
		event.LocalCandidateType = pair.Local.Typ.String()
		event.RemoteCandidateType = pair.Remote.Typ.String()
		if pair.Local.Typ == webrtc.ICECandidateTypeRelay || pair.Remote.Typ == webrtc.ICECandidateTypeRelay {
			event.Route = "relay"
			// Use only the selected relay allocation address, never ICE URLs,
			// credentials, peer addresses or allocation ports.
			address := pair.Remote.Address
			if pair.Local.Typ == webrtc.ICECandidateTypeRelay {
				address = pair.Local.Address
			}
			if address != "" {
				sum := sha256.Sum256([]byte(address))
				event.RelayID = hex.EncodeToString(sum[:6])
			}
		}
		event.RouteProtocol = pair.Local.Protocol.String()
		event.LocalAddress = pair.Local.Address
		event.RemoteAddress = pair.Remote.Address
		if pair.Local.Typ == webrtc.ICECandidateTypeRelay {
			// Candidate-pair protocol is frequently UDP even for TURN/TCP.
			// Verify stats still refer to this selected pair, or leave the
			// first-hop protocol unknown during an ICE transition.
			before, ok := ice.GetSelectedCandidatePairStats()
			if ok {
				report := pc.GetStats()
				after, stillSelected := ice.GetSelectedCandidatePairStats()
				current, pairErr := ice.GetSelectedCandidatePair()
				if stillSelected && before.LocalCandidateID == after.LocalCandidateID && before.RemoteCandidateID == after.RemoteCandidateID &&
					pairErr == nil && current != nil && sameRouteCandidate(pair.Local, current.Local) && sameRouteCandidate(pair.Remote, current.Remote) {
					event.LocalRelayProtocol = relayProtocolFromStats(report, before.LocalCandidateID, pair.Local)
				}
			}
		}
	}
	if stats, ok := ice.GetSelectedCandidatePairStats(); ok && stats.CurrentRoundTripTime > 0 {
		ms := max(1, int(stats.CurrentRoundTripTime*1000+0.5))
		event.RTT = &ms
	}
	return event
}

// videoPackets totals the received and lost RTP packets of the video
// streams (lost as reported by the receiver's statistics).
func videoPackets(pc *webrtc.PeerConnection) (received, lost int64, ok bool) {
	for _, stat := range pc.GetStats() {
		if in, isIn := stat.(webrtc.InboundRTPStreamStats); isIn && in.Kind == "video" {
			received += int64(in.PacketsReceived)
			lost += int64(in.PacketsLost)
			ok = true
		}
	}
	return received, lost, ok
}

// Pion may generate a different private stats ID each time it converts the
// same selected candidate. Compare stable wire-visible identity instead.
func sameRouteCandidate(a, b *webrtc.ICECandidate) bool {
	return a != nil && b != nil && a.Foundation == b.Foundation && a.Priority == b.Priority && a.Address == b.Address &&
		a.Port == b.Port && a.Typ == b.Typ && a.Protocol == b.Protocol && a.Component == b.Component &&
		a.RelatedAddress == b.RelatedAddress && a.RelatedPort == b.RelatedPort && a.TCPType == b.TCPType
}

func relayProtocolFromStats(report webrtc.StatsReport, id string, candidate *webrtc.ICECandidate) string {
	stats, ok := report[id].(webrtc.ICECandidateStats)
	if !ok || id == "" || stats.ID != id || candidate == nil || candidate.Typ != webrtc.ICECandidateTypeRelay || stats.Type != webrtc.StatsTypeLocalCandidate || stats.Deleted ||
		stats.CandidateType != webrtc.ICECandidateTypeRelay || stats.IP != candidate.Address || stats.Port != int32(candidate.Port) ||
		stats.Protocol != candidate.Protocol.String() {
		return ""
	}
	switch stats.RelayProtocol {
	case "udp", "tcp", "tls":
		return stats.RelayProtocol
	default:
		return ""
	}
}
