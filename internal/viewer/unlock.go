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
