// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"context"
	"time"

	"github.com/pion/webrtc/v4"
)

// These settings are negotiated only for mobile account sessions. A usable
// TURN pair need not wait for a direct path. Pion can later nominate a
// better validated pair without switching DTLS, media tracks or channels.
func ConfigureHandoff(se *webrtc.SettingEngine, relayOnly bool) {
	filterPaths(se)
	se.SetRelayAcceptanceMinWait(0)
	// A successful reflexive check can precede host/host by one LAN
	// round trip. Keep relay immediately eligible for a cellular restart.
	se.SetSrflxAcceptanceMinWait(60 * time.Millisecond)
	se.SetPrflxAcceptanceMinWait(60 * time.Millisecond)
	if !relayOnly {
		_ = se.SetICERenomination(webrtc.WithRenominationInterval(time.Second))
	}
}

// Restart gathering starts inside CreateOffer / SetRemoteDescription. Arm
// this before either call. Don't wait for a stalled TCP allocation once UDP
// TURN is available (or vice versa). Without a relay retain the normal bound.
func (r *Recovery) gatherer(pc *webrtc.PeerConnection) func(context.Context, webrtc.SessionDescription) error {
	if !r.Mobile {
		return func(ctx context.Context, d webrtc.SessionDescription) error { return Gather(ctx, pc, d, 2*time.Second) }
	}
	relay := make(chan struct{}, 1)
	pc.OnICECandidate(func(c *webrtc.ICECandidate) {
		if c != nil && c.Typ == webrtc.ICECandidateTypeRelay {
			select {
			case relay <- struct{}{}:
			default:
			}
		}
	})
	return func(ctx context.Context, d webrtc.SessionDescription) error {
		done := webrtc.GatheringCompletePromise(pc)
		if err := pc.SetLocalDescription(d); err != nil {
			return err
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-done:
		case <-relay:
		case <-time.After(2 * time.Second):
		}
		return ctx.Err()
	}
}
