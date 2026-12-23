// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

func (s *hostSession) bindClipboard(pc *webrtc.PeerConnection) (*hostio.ClipboardSender, error) {
	channel, err := pc.CreateDataChannel(hostio.ClipboardChannel, nil)
	if err != nil {
		return nil, err
	}
	var receiver hostio.ClipboardReceiver
	limit := rateWindow{max: 8}
	channel.OnMessage(func(wire webrtc.DataChannelMessage) {
		if s.activePeer.Load() != pc || s.ctx.Err() != nil {
			return
		}
		if wire.IsString && !limit.allow() {
			receiver = hostio.ClipboardReceiver{}
			return
		}
		if clip, ok := receiver.Receive(wire, false); ok {
			s.events.sendPeerClipboard(Event{Kind: hostio.ClipboardChannel, RichClip: &clip},
				pc, &s.activePeer, &s.inputState)
		}
	})
	return &hostio.ClipboardSender{Channel: channel}, nil
}
