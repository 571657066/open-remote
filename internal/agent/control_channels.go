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

package agent

import (
	"bytes"
	"encoding/json"
	"strings"
	"sync/atomic"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

type peerQuality struct {
	peer    *webrtc.PeerConnection
	message hostio.QualityMessage
}
type peerDisplay struct {
	peer    *webrtc.PeerConnection
	message hostio.DisplayMessage
}
type peerRoute struct {
	peer    *webrtc.PeerConnection
	message hostio.RouteMessage
}
type peerLaunch struct {
	peer    *webrtc.PeerConnection
	message hostio.LaunchMessage
}
type controlEvents struct {
	qualityOpened   chan *webrtc.PeerConnection
	qualityRequests chan peerQuality
	displayOpened   chan *webrtc.PeerConnection
	displayRequests chan peerDisplay
	routeRequests   chan peerRoute
	launchRequests  chan peerLaunch
	unlockRequests  chan peerUnlock
}

func newControlEvents() *controlEvents {
	return &controlEvents{make(chan *webrtc.PeerConnection, 8), make(chan peerQuality, 8), make(chan *webrtc.PeerConnection, 8), make(chan peerDisplay, 8), make(chan peerRoute, 32), make(chan peerLaunch, 8), make(chan peerUnlock, 8)}
}

type hostControls struct {
	quality, display, route, launch, clipboard, cursor, unlock *webrtc.DataChannel
	cursorRequested                                            atomic.Bool
	lastCursorPNG                                              []byte // Owned by the session loop.
	lastCursorFull                                             time.Time
}

func (c *hostControls) forwardCursor(data []byte) bool {
	if !c.cursorRequested.Load() {
		return false
	}
	state, valid := hostio.DecodeCursorMessage(data, nil)
	if !valid {
		return false
	}
	if c.cursor.ReadyState() != webrtc.DataChannelStateOpen ||
		c.cursor.BufferedAmount() >= hostio.CursorMaxMessage {
		return true
	}
	image := state.PNG
	// Periodically repeat the full visible shape so a viewer can recover
	// if it missed the first update during peer activation.
	delta := state.Visible && bytes.Equal(image, c.lastCursorPNG) &&
		time.Since(c.lastCursorFull) < 2*time.Second
	if delta {
		state.PNG = nil
		position, err := json.Marshal(hostio.CursorMessage{Kind: "cursor-state", Cursor: state})
		if err != nil {
			return true
		}
		data = position
	}
	if err := c.cursor.SendText(string(data)); err == nil && state.Visible && !delta {
		c.lastCursorPNG = image
		c.lastCursorFull = time.Now()
	}
	return true
}

func hasTURN(approved sigproto.Message) bool {
	for _, server := range approved.ICEServers {
		for _, url := range server.URLs {
			if strings.HasPrefix(strings.ToLower(url), "turn:") || strings.HasPrefix(strings.ToLower(url), "turns:") {
				return true
			}
		}
	}
	return false
}

func createHostControls(pc *webrtc.PeerConnection, approved sigproto.Message, events *eventWriter, input *inputGate, active *atomic.Pointer[webrtc.PeerConnection], files *sessionFiles, notice *controlEvents, routeProbe bool) (*hostControls, error) {
	if files != nil {
		if err := bindFileChannel(pc, files, events); err != nil {
			return nil, err
		}
	}
	clip, err := bindChannels(pc, approved, events, input, active)
	if err != nil {
		return nil, err
	}
	quality, err := pc.CreateDataChannel("quality-v1", nil)
	if err != nil {
		return nil, err
	}
	c := &hostControls{quality: quality, clipboard: clip}
	quality.OnOpen(func() {
		select {
		case notice.qualityOpened <- pc:
		default:
		}
	})
	quality.OnMessage(func(data webrtc.DataChannelMessage) {
		received := time.Now()
		var m hostio.QualityMessage
		if active.Load() != pc || !data.IsString || len(data.Data) > 1024 || json.Unmarshal(data.Data, &m) != nil {
			return
		}
		// Answer here instead of the session queue, and exclude host processing
		// time measured on the monotonic clock from the network round trip.
		if m.Kind == "frame-clock-ping" && m.ClockClientUs > 0 {
			sent := time.Now()
			body, err := json.Marshal(hostio.QualityMessage{Kind: "frame-clock-pong", ClockClientUs: m.ClockClientUs,
				ClockHostRecvUs: received.UnixMicro(), ClockHostSendUs: sent.UnixMicro(), ClockHostWorkUs: sent.Sub(received).Microseconds()})
			if err == nil && quality.ReadyState() == webrtc.DataChannelStateOpen {
				_ = quality.SendText(string(body))
			}
			return
		}
		if !(hostio.ValidQualityRequest(m) || hostio.ValidCodecRequest(m) || hostio.ValidVideoFormat(m) ||
			hostio.ValidModeRequest(m) || hostio.ValidSessionRequest(m) ||
			m.Kind == hostio.AWDLRisk && m.AWDLRisk != nil ||
			m.Kind == "color-unavailable" && hostio.IsAdvancedColor(m.Codec) ||
			m.Kind == "observe-startup" || m.Kind == "observe-input" ||
			m.Kind == hostio.ObserveStreamHealth && (approved.Mode == sigproto.ModeControl || approved.Mode == sigproto.ModeView) ||
			m.Kind == "video-fatal-received" && hostio.ValidQualityID(m.ID)) {
			return
		}
		if approved.Mode == sigproto.ModeDisplay && m.Kind != "video-fatal-received" {
			return
		}
		select {
		case notice.qualityRequests <- peerQuality{pc, m}:
		default:
		}
	})
	if approved.Mode == sigproto.ModeDisplay {
		return c, nil
	}
	display, err := pc.CreateDataChannel("display-v1", nil)
	if err != nil {
		return nil, err
	}
	cursor, err := pc.CreateDataChannel(hostio.CursorChannel, nil)
	if err != nil {
		return nil, err
	}
	c.display, c.cursor = display, cursor
	setCursor := func(enabled bool) {
		if active.Load() != pc || c.cursorRequested.Swap(enabled) == enabled {
			return
		}
		kind := "cursor-stream-stop"
		if enabled {
			kind = "cursor-stream-start"
		}
		events.sendPeerEvent(Event{Kind: kind}, pc, active)
	}
	cursorLimiter := rateWindow{max: 12, interval: 5 * time.Second}
	cursor.OnMessage(func(data webrtc.DataChannelMessage) {
		if !data.IsString || len(data.Data) > 11 || !cursorLimiter.allow() {
			return
		}
		switch string(data.Data) {
		case "subscribe":
			setCursor(true)
		case "unsubscribe":
			setCursor(false)
		}
	})
	cursor.OnClose(func() { setCursor(false) })
	display.OnOpen(func() {
		select {
		case notice.displayOpened <- pc:
		default:
		}
	})
	display.OnMessage(func(data webrtc.DataChannelMessage) {
		var m hostio.DisplayMessage
		if active.Load() != pc || !data.IsString || len(data.Data) > 1024 || json.Unmarshal(data.Data, &m) != nil || !(hostio.ValidDisplayRequest(m) || (m.Kind == "confirm" || m.Kind == "retry" || m.Kind == "fatal-received") && hostio.ValidDisplayID(m.ID) || m.Kind == "refresh") {
			return
		}
		select {
		case notice.displayRequests <- peerDisplay{pc, m}:
		default:
		}
	})
	if approved.Mode == sigproto.ModeControl {
		launch, e := pc.CreateDataChannel("launch-v1", nil)
		if e != nil {
			return nil, e
		}
		c.launch = launch
		launchLimiter := rateWindow{max: 5, interval: 5 * time.Second}
		launch.OnMessage(func(data webrtc.DataChannelMessage) {
			var m hostio.LaunchMessage
			if active.Load() != pc || !data.IsString || len(data.Data) > 512 || json.Unmarshal(data.Data, &m) != nil || !hostio.ValidLaunchRequest(m) || !launchLimiter.allow() {
				return
			}
			select {
			case notice.launchRequests <- peerLaunch{pc, m}:
			default:
			}
		})
	}
	if approved.Mode == sigproto.ModeControl && approved.Account {
		unlock, e := pc.CreateDataChannel(hostio.UnlockChannel, nil)
		if e != nil {
			return nil, e
		}
		c.unlock = unlock
		unlockLimiter := rateWindow{max: 8, interval: 5 * time.Second}
		unlock.OnMessage(func(data webrtc.DataChannelMessage) {
			if active.Load() != pc || !data.IsString || len(data.Data) > hostio.UnlockMessageLimit || !unlockLimiter.allow() {
				return
			}
			var request hostio.UnlockRequest
			if json.Unmarshal(data.Data, &request) != nil || !request.Valid() {
				return
			}
			select {
			case notice.unlockRequests <- peerUnlock{pc, request}:
			default:
			}
		})
	}
	if routeProbe && hasTURN(approved) {
		route, e := pc.CreateDataChannel("route-v1", nil)
		if e != nil {
			return nil, e
		}
		c.route = route
		route.OnMessage(func(data webrtc.DataChannelMessage) {
			var m hostio.RouteMessage
			if !data.IsString || len(data.Data) > hostio.RouteMaxMessage || json.Unmarshal(data.Data, &m) != nil {
				return
			}
			select {
			case notice.routeRequests <- peerRoute{pc, m}:
			default:
			}
		})
	}
	return c, nil
}
