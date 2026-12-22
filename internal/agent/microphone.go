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
	"encoding/binary"
	"encoding/json"
	"sync"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

type hostMicrophone struct {
	mu      sync.Mutex
	events  *eventWriter
	control *webrtc.DataChannel
	last    uint32
	epoch   uint32
	ready   bool
	setup   bool
}

func bindMicrophone(pc *webrtc.PeerConnection, events *eventWriter) (*hostMicrophone, error) {
	control, err := pc.CreateDataChannel(hostio.MicrophoneControl, nil)
	if err != nil {
		return nil, err
	}
	lifetime := uint16(60)
	media, err := pc.CreateDataChannel(hostio.MicrophoneMedia, &webrtc.DataChannelInit{MaxPacketLifeTime: &lifetime})
	if err != nil {
		return nil, err
	}
	m := &hostMicrophone{events: events, control: control}
	requests := rateWindow{max: 12}
	control.OnMessage(func(data webrtc.DataChannelMessage) {
		var request hostio.MicrophoneMessage
		if !data.IsString || len(data.Data) > 256 || json.Unmarshal(data.Data, &request) != nil || !request.ValidRequest() {
			return
		}
		m.mu.Lock()
		defer m.mu.Unlock()
		if request.Kind == "microphone-stop" {
			if request.Epoch == m.epoch {
				m.stopLocked()
			}
			return
		}
		if request.Epoch <= m.last || !requests.allow() || pc.ConnectionState() != webrtc.PeerConnectionStateConnected || media.ReadyState() != webrtc.DataChannelStateOpen {
			return
		}
		m.stopLocked()
		m.last, m.epoch = request.Epoch, request.Epoch
		m.setup = request.InstallDriver
		m.events.send(Event{Kind: request.Kind, Epoch: request.Epoch, InstallDriver: request.InstallDriver})
	})
	packets := rateWindow{max: 80}
	media.OnMessage(func(data webrtc.DataChannelMessage) {
		if data.IsString || len(data.Data) <= 4 || len(data.Data) > 4+hostio.MicrophoneMaxOpus || !packets.allow() {
			return
		}
		epoch := binary.BigEndian.Uint32(data.Data)
		m.mu.Lock()
		defer m.mu.Unlock()
		if m.ready && epoch == m.epoch && pc.ConnectionState() == webrtc.PeerConnectionStateConnected {
			m.events.send(Event{Kind: "microphone-packet", Epoch: epoch, Packet: data.Data[4:]})
		}
	})
	control.OnClose(m.stop)
	media.OnClose(m.stop)
	return m, nil
}

func (m *hostMicrophone) result(data []byte) {
	var result hostio.MicrophoneMessage
	if len(data) > 256 || json.Unmarshal(data, &result) != nil || !result.ValidResult() {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if result.Epoch != m.epoch {
		return
	}
	if result.Kind == "microphone-setup" {
		if m.setup && !m.ready {
			m.setup = false
			payload, _ := json.Marshal(result)
			if err := m.control.SendText(string(payload)); err != nil {
				m.stopLocked()
			}
		}
		return
	}
	m.ready = result.Kind == "microphone-ready"
	payload, _ := json.Marshal(result)
	if err := m.control.SendText(string(payload)); err != nil || !m.ready {
		m.stopLocked()
	}
}

func (m *hostMicrophone) stopLocked() {
	if m.epoch != 0 {
		m.events.send(Event{Kind: "microphone-stop", Epoch: m.epoch})
		m.epoch, m.ready = 0, false
		m.setup = false
	}
}

func (m *hostMicrophone) stop() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.stopLocked()
}
