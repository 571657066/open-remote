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
	"slices"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/interceptor"
	"github.com/pion/interceptor/pkg/nack"
	"github.com/pion/webrtc/v4"
)

// nackMaxPerPacket bounds how often one sequence number is NACKed. Pion
// hands a repaired (RTX) packet to the track without passing it through the
// media stream's NACK generator, so the generator never learns the gap was
// filled: its last-consecutive mark sticks at the first loss for a whole
// receive log (maxHighRateReorder packets, ~10 s at 15 Mbps) and every
// nackInterval it would NACK every packet missed since, repaired or not.
// The host's responder caps retransmissions at GCC's target (about 1 Mbps
// once loss has cut it), works through each NACK oldest first and stops at
// the cap, so without this bound the budget goes to packets the viewer
// already has and fresh gaps are never repaired.
const nackMaxPerPacket = 3

func isNACK(f interceptor.RTCPFeedback) bool { return f.Type == "nack" && f.Parameter == "" }

var (
	tickNACK    bool
	lateRepairs = tickNACK
)

// newAPI is pion's default API (codecs, NACK, RTCP reports, TWCC feedback
// for the host's bandwidth estimate) except that receiveVideoFrames asks for
// missing packets itself (see gapNACK). Pion's generator only stays for its
// SDP feedback lines.
func newAPI(settings webrtc.SettingEngine) *webrtc.API {
	engine := &webrtc.MediaEngine{}
	registry := &interceptor.Registry{}
	if engine.RegisterDefaultCodecs() != nil || hostio.RegisterHEVCColor(engine) != nil || webrtc.RegisterDefaultInterceptorsWithOptions(engine, registry,
		webrtc.WithNackGeneratorOptions(nack.GeneratorInterval(nackInterval), nack.GeneratorSize(maxHighRateReorder), nack.GeneratorMaxNacksPerPacket(nackMaxPerPacket),
			nack.GeneratorStreamsFilter(func(info *interceptor.StreamInfo) bool {
				return tickNACK && slices.ContainsFunc(info.RTCPFeedback, isNACK)
			}))) != nil {
		return webrtc.NewAPI(webrtc.WithSettingEngine(settings))
	}
	registry.Add(repairTapFactory{})
	return webrtc.NewAPI(webrtc.WithSettingEngine(settings), webrtc.WithMediaEngine(engine), webrtc.WithInterceptorRegistry(registry))
}
