// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
