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
	"strings"
	"sync"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

type multiScreenViewer struct {
	enabled    bool
	mu         sync.Mutex
	layout     hostio.MultiScreenLayout
	split      bool
	transition bool
	wantsMulti bool
}

func (s *viewerSession) receiveMultiScreenTrack(pc *webrtc.PeerConnection, track *webrtc.TrackRemote, slot uint8) {
	mime := track.Codec().MimeType
	if (!s.multiScreen.enabled && !s.windowRemote.enabled) ||
		(!strings.EqualFold(mime, webrtc.MimeTypeH264) && !strings.EqualFold(mime, webrtc.MimeTypeH265)) {
		return
	}
	var decoderEpoch uint32
	var lastRequest time.Time
	var windowDecoderEpoch uint32
	var lastWindowRequest time.Time
	receiveVideoFrames(pc, track, func(frame []byte, _ time.Time) {
		if winEpoch := hostio.WindowFrameEpoch(frame); winEpoch != 0 {
			s.receiveWindowFrame(pc, track, slot, winEpoch, frame, &windowDecoderEpoch, &lastWindowRequest)
			return
		}
		if !s.multiScreen.enabled {
			return
		}
		epoch := hostio.MultiScreenFrameEpoch(frame)
		if epoch == 0 || len(frame) > hostio.MaxFrame-hostio.MultiScreenHeader {
			return
		}
		m := &s.multiScreen
		m.mu.Lock()
		defer m.mu.Unlock()
		id := hostio.DisplayFrameID(frame)
		if epoch != m.layout.Epoch || int(slot) >= len(m.layout.Tiles) || !s.allowDisplayFrame(id, slot) {
			return
		}
		if epoch != decoderEpoch {
			if !hostio.ContainsIDR(frame) {
				if time.Since(lastRequest) >= 500*time.Millisecond {
					lastRequest = time.Now()
					requestVideoKeyframe(pc, track)
				}
				return
			}
			decoderEpoch = epoch
		}
		if s.out.write(hostio.VideoMultiScreen, hostio.PackMultiScreen(slot, epoch, frame)) == nil && id != "" {
			s.observedDisplayFrame(id, slot)
		}
	}, nil)
}

func (s *viewerSession) bindMultiScreenChannel(dc *webrtc.DataChannel) {
	if !s.multiScreen.enabled {
		_ = dc.Close()
		return
	}
	dc.OnMessage(func(message webrtc.DataChannelMessage) {
		var layout hostio.MultiScreenLayout
		if !message.IsString || len(message.Data) > 4096 || json.Unmarshal(message.Data, &layout) != nil {
			return
		}
		if layout.Kind == "multiscreen-stats" {
			s.receiveMultiScreenStats(message.Data)
			return
		}
		if !layout.Valid() {
			return
		}
		m := &s.multiScreen
		m.mu.Lock()
		defer m.mu.Unlock()
		changed := layout.Epoch != 0 && m.layout.Epoch != layout.Epoch
		m.layout = layout
		if m.wantsMulti == (layout.Epoch != 0) || layout.Error != "" || !layout.Available {
			m.transition = false
		}
		s.out.event(Event{Kind: layout.Kind, MultiScreen: &layout})
		if changed {
			for _, receiver := range s.pc.GetReceivers() {
				if track := receiver.Track(); track != nil && hostio.MultiScreenSlot(track.ID()) != 0 {
					requestVideoKeyframe(s.pc, track)
				}
			}
		}
	})
	dc.OnClose(func() {
		m := &s.multiScreen
		m.mu.Lock()
		defer m.mu.Unlock()
		m.layout = hostio.MultiScreenLayout{}
		m.transition = false
		s.out.event(Event{Kind: "multiscreen-state", MultiScreen: &m.layout})
	})
}

func (s *viewerSession) setMultiScreen(enabled bool) {
	m := &s.multiScreen
	m.mu.Lock()
	m.wantsMulti = enabled
	m.transition = true
	m.mu.Unlock()
	if dc := s.channels[hostio.MultiScreenChannel]; s.isConnected && dc != nil && dc.ReadyState() == webrtc.DataChannelStateOpen {
		body, _ := json.Marshal(struct {
			Kind    string `json:"kind"`
			Enabled bool   `json:"enabled"`
		}{"multiscreen-set", enabled})
		if dc.SendText(string(body)) == nil {
			return
		}
	}
	m.mu.Lock()
	m.transition = false
	m.mu.Unlock()
	s.out.event(Event{Kind: "multiscreen-state", MultiScreen: &hostio.MultiScreenLayout{Error: "多屏连接不可用"}})
}

func (s *viewerSession) allowsMultiScreenInput(input hostio.Input) bool {
	if input.MultiScreenEpoch == 0 {
		return true
	}
	m := &s.multiScreen
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.layout.AcceptsInput(input)
}

func (s *viewerSession) receiveMultiScreenStats(data []byte) {
	var stats hostio.MultiScreenStats
	if json.Unmarshal(data, &stats) != nil {
		return
	}
	m := &s.multiScreen
	m.mu.Lock()
	defer m.mu.Unlock()
	if stats.Epoch == 0 || stats.Epoch != m.layout.Epoch || len(stats.Screens) != len(m.layout.Tiles) ||
		stats.Estimate < 0 || stats.Budget < 0 {
		return
	}
	for i, screen := range stats.Screens {
		if screen.Display != m.layout.Tiles[i].ID || screen.TargetBps < 0 || screen.SentBps < 0 || screen.FPS < 0 {
			return
		}
	}
	s.out.event(Event{Kind: "multiscreen-stats", MultiScreenStats: &stats})
}

// Control and video can arrive in either order. Keep the picture already
// shown until the requested slot delivers its marked random-access frame.
func (s *viewerSession) allowDisplayFrame(id string, slot uint8) bool {
	s.displayMu.Lock()
	defer s.displayMu.Unlock()
	return s.displayPendingID == "" || s.displayPendingSlot != slot || s.displaySeen || id == s.displayPendingID
}

func (s *viewerSession) observedDisplayFrame(id string, slot uint8) {
	s.displayMu.Lock()
	match := id != "" && id == s.displayPendingID && slot == s.displayPendingSlot
	if match {
		s.displaySeen = true
	}
	s.displayMu.Unlock()
	if !match {
		return
	}
	kind := "display-frame"
	if slot != 0 {
		kind = "display-multiscreen-frame"
	}
	s.out.event(Event{Kind: kind, ID: id, ScreenSlot: slot})
}
