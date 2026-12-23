// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package routechannel

import (
	"encoding/json"
	"fmt"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// Send writes one route control message on the open data channel.
func Send(dc *webrtc.DataChannel, message hostio.RouteMessage) error {
	if dc == nil || dc.ReadyState() != webrtc.DataChannelStateOpen {
		return fmt.Errorf("route channel unavailable")
	}
	data, err := json.Marshal(message)
	if err != nil || len(data) > hostio.RouteMaxMessage {
		return fmt.Errorf("invalid route message")
	}
	return dc.SendText(string(data))
}

// SendSDP sends the SDP chunks in order, stopping at the first error.
func SendSDP(dc *webrtc.DataChannel, id, phase, sdp string) error {
	chunks, err := hostio.SplitRouteSDP(id, phase, sdp)
	if err != nil {
		return err
	}
	for _, chunk := range chunks {
		if err = Send(dc, chunk); err != nil {
			return err
		}
	}
	return nil
}
