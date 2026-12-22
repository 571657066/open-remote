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
	"slices"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// All methods run with the active peer's media lock held.
type colorViewer struct {
	request     string
	shown       bool
	firstSerial uint32
	lastSerial  uint32
	display     string
	displayFrom uint32
	base        []byte
	receiver    hostio.ColorReceiver
}

func (s *viewerSession) allowColor(codec string) bool {
	return hostio.IsAdvancedColor(codec) && slices.Contains(s.nativeCodecs, codec)
}

func (s *viewerSession) colorFrame(dc *webrtc.DataChannel, message webrtc.DataChannelMessage) {
	if message.IsString {
		return
	}
	color := &s.color
	wire, serial, display, valid := color.receiver.Receive(message.Data)
	if !valid {
		_ = dc.Close()
		return
	}
	if wire == nil {
		return
	}
	raw, err := hostio.DecodeColor(wire, color.base)
	format, encodedSerial, valid := hostio.ParseColorPixels(raw)
	if err != nil || !valid || encodedSerial != serial || !s.allowColor(format.Codec) {
		_ = dc.Close()
		return
	}
	color.base = raw
	if format.Codec == s.mediaOutput.activeCodec {
		if display != "" {
			s.displayMu.Lock()
			pending := display == s.displayPendingID
			s.displayMu.Unlock()
			if pending {
				color.display, color.displayFrom = display, serial
				// Re-arm the native presentation callback for this full frame.
				s.out.event(Event{Kind: "color-track", Codec: format.Codec, Epoch: serial})
			}
		}
		if err := s.out.write(hostio.VideoColor, raw); err != nil {
			return
		}
		if color.firstSerial == 0 {
			color.firstSerial = serial
		}
		color.lastSerial = serial
		s.meters.frames.Add(1)
		s.meters.bytes.Add(uint64(len(wire)))
	}
	var receipt [4]byte
	binary.BigEndian.PutUint32(receipt[:], serial)
	_ = dc.Send(receipt[:])
}

func (s *viewerSession) colorRendered(dc *webrtc.DataChannel, cmd Command) {
	s.mediaOutput.withActive(s.pc, func() {
		color := &s.color
		if hostio.IsHEVCColor(cmd.Codec) {
			if !color.shown && s.allowColor(cmd.Codec) && cmd.Codec == s.mediaOutput.activeCodec &&
				color.request != "" && color.request == cmd.ID {
				body, _ := json.Marshal(hostio.QualityMessage{Kind: "codec-presented", ID: cmd.ID, Codec: cmd.Codec})
				if dc != nil && dc.SendText(string(body)) == nil {
					color.shown = true
				}
			}
			return
		}
		if cmd.Codec != s.mediaOutput.activeCodec || !s.allowColor(cmd.Codec) ||
			cmd.Epoch == 0 || int32(color.lastSerial-cmd.Epoch) < 0 {
			return
		}
		if color.display != "" && int32(cmd.Epoch-color.displayFrom) >= 0 {
			s.mediaOutput.displayFrame(color.display)
			color.display = ""
		}
		if color.shown ||
			color.request == "" || color.firstSerial == 0 ||
			int32(cmd.Epoch-color.firstSerial) < 0 {
			return
		}
		body, _ := json.Marshal(hostio.QualityMessage{Kind: "codec-presented", ID: color.request, Codec: cmd.Codec})
		if dc != nil && dc.SendText(string(body)) == nil {
			color.shown = true
		}
	})
}
