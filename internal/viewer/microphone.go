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
	"encoding/binary"
	"encoding/json"

	"github.com/pepedd864/open-remote/internal/hostio"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

func (s *viewerSession) bindMicrophoneControl(peer *webrtc.PeerConnection, dc *webrtc.DataChannel) {
	dc.OnMessage(func(data webrtc.DataChannelMessage) {
		var result hostio.MicrophoneMessage
		if data.IsString && len(data.Data) <= 256 && json.Unmarshal(data.Data, &result) == nil && result.ValidResult() {
			s.mediaOutput.withActive(peer, func() {
				s.out.event(Event{Kind: result.Kind, Epoch: result.Epoch, Error: result.Error})
			})
		}
	})
}

func (s *viewerSession) openMicrophoneChannel(label string) *webrtc.DataChannel {
	if dc := s.channels[label]; dc != nil && dc.ReadyState() == webrtc.DataChannelStateOpen {
		return dc
	}
	return nil
}

func (s *viewerSession) maybeEmitMicrophoneAvailable() {
	if !s.micAvailableSent && s.isConnected && s.openMicrophoneChannel(hostio.MicrophoneControl) != nil && s.openMicrophoneChannel(hostio.MicrophoneMedia) != nil {
		s.micAvailableSent = true
		s.out.event(Event{Kind: "microphone-available"})
	}
}

func (s *viewerSession) handleMicrophoneCommand(cmd Command) {
	if s.accepted.Mode != sigproto.ModeControl || cmd.Epoch == 0 {
		return
	}
	if cmd.Kind == "microphone-packet" {
		dc := s.openMicrophoneChannel(hostio.MicrophoneMedia)
		if s.isConnected && dc != nil && len(cmd.Packet) > 0 && len(cmd.Packet) <= hostio.MicrophoneMaxOpus && dc.BufferedAmount() <= 4096 {
			_ = dc.Send(append(binary.BigEndian.AppendUint32(nil, cmd.Epoch), cmd.Packet...))
		}
		return
	}
	control := s.openMicrophoneChannel(hostio.MicrophoneControl)
	request := hostio.MicrophoneMessage{Kind: cmd.Kind, Epoch: cmd.Epoch, InstallDriver: cmd.InstallDriver}
	if request.ValidRequest() && control != nil && (cmd.Kind == "microphone-stop" || s.isConnected && s.openMicrophoneChannel(hostio.MicrophoneMedia) != nil) {
		payload, _ := json.Marshal(request)
		if err := control.SendText(string(payload)); err == nil {
			return
		}
	}
	if cmd.Kind == "microphone-start" {
		s.out.event(Event{Kind: "microphone-error", Epoch: cmd.Epoch, Error: "microphone-link-unavailable"})
	}
}
