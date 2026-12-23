// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"encoding/json"

	"github.com/pepedd864/open-remote/internal/hostio"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

func (s *viewerSession) handleUnlockCommand(request *hostio.UnlockRequest) {
	if request == nil || !request.Valid() {
		return
	}
	status := "unavailable"
	if s.probe != nil {
		status = "busy"
	} else if s.isConnected && s.accepted.Mode == sigproto.ModeControl {
		dc := s.channels[hostio.UnlockChannel]
		if dc != nil && dc.ReadyState() == webrtc.DataChannelStateOpen {
			if body, err := json.Marshal(request); err == nil {
				if err := dc.SendText(string(body)); err == nil {
					return
				}
			}
		}
	}
	s.out.event(Event{Kind: "unlock-result", Unlock: &hostio.UnlockReply{ID: request.ID, Status: status}})
}
