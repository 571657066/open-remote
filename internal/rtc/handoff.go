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
