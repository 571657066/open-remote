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
	"context"
	"fmt"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/rtc"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

type viewerRouteMessage struct {
	peer    *webrtc.PeerConnection
	message hostio.RouteMessage
}

type viewerRouteFrame struct {
	peer      *webrtc.PeerConnection
	id, phase string
	data      []byte
}

// viewerRouteStage owns a second relay-only connection. The authenticated
// existing connection carries its SDP; this helper never changes permissions
// or makes the staged peer active.
type viewerRouteStage struct {
	pc         *webrtc.PeerConnection
	answer     string
	videoReady <-chan struct{}
}

type viewerRouteProbe struct {
	id             string
	phase          string
	offer          hostio.RouteAssembler
	stage          *viewerRouteStage
	cancel         context.CancelFunc
	ctx            context.Context
	channels       map[string]*webrtc.DataChannel
	videoReady     bool
	timer          *time.Timer
	commit         bool
	txn            *hostio.ViewerRouteTransaction
	oldPC          *webrtc.PeerConnection
	oldChannels    map[string]*webrtc.DataChannel
	mediaActivated bool
	errorText      string
	dropKind       string
	dropped        bool
}

type viewerStageResult struct {
	id    string
	stage *viewerRouteStage
	err   error
}

func buildViewerStage(ctx context.Context, includeLoopback, loopbackOnly bool, accepted sigproto.Message, offer string, media *routeMedia, onChannel func(*webrtc.PeerConnection, *webrtc.DataChannel), onState func(*webrtc.PeerConnection, webrtc.PeerConnectionState)) (stage *viewerRouteStage, err error) {
	config := accepted
	config.RelayOnly = true
	settings := webrtc.SettingEngine{}
	rtc.ConfigureSettings(&settings, includeLoopback, loopbackOnly, hostio.ClipboardWireMax)
	pc, err := newAPI(settings).NewPeerConnection(rtc.PeerConfig(config))
	if err != nil {
		return nil, err
	}
	defer func() {
		if err != nil {
			media.abort(pc)
			_ = pc.Close()
		}
	}()
	ready, ok := media.prepare(pc)
	if !ok {
		return nil, fmt.Errorf("another route switch is in progress")
	}
	pc.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) { receive(pc, track, media) })
	if onChannel != nil {
		pc.OnDataChannel(func(dc *webrtc.DataChannel) { onChannel(pc, dc) })
	}
	if onState != nil {
		pc.OnConnectionStateChange(func(state webrtc.PeerConnectionState) { onState(pc, state) })
	}
	if err = pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: offer}); err != nil {
		return nil, err
	}
	answer, err := pc.CreateAnswer(nil)
	if err != nil {
		return nil, err
	}
	if err = rtc.Gather(ctx, pc, answer, 8*time.Second); err != nil {
		return nil, err
	}
	return &viewerRouteStage{pc: pc, answer: pc.LocalDescription().SDP, videoReady: ready}, nil
}
