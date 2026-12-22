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

type windowRemoteViewer struct {
	enabled bool
	mu      sync.Mutex
	state   hostio.WindowMessage
	active  map[uint8]hostio.WindowStream
}

func (s *viewerSession) receiveWindowTrack(pc *webrtc.PeerConnection, track *webrtc.TrackRemote, slot uint8) {
	if !s.windowRemote.enabled {
		return
	}
	mime := track.Codec().MimeType
	if !strings.EqualFold(mime, webrtc.MimeTypeH265) && !strings.EqualFold(mime, webrtc.MimeTypeH264) {
		return
	}
	var windowDecoderEpoch uint32
	var lastWindowRequest time.Time
	receiveVideoFrames(pc, track, func(frame []byte, _ time.Time) {
		winEpoch := hostio.WindowFrameEpoch(frame)
		if winEpoch == 0 {
			return
		}
		s.receiveWindowFrame(pc, track, slot, winEpoch, frame, &windowDecoderEpoch, &lastWindowRequest)
	}, nil)
}

func (s *viewerSession) receiveWindowFrame(pc *webrtc.PeerConnection, track *webrtc.TrackRemote, slot uint8, epoch uint32, frame []byte, decoderEpoch *uint32, lastRequest *time.Time) {
	if !s.windowRemote.enabled || len(frame) > hostio.MaxFrame-hostio.WindowHeader {
		return
	}
	w := &s.windowRemote
	w.mu.Lock()
	stream, ok := w.active[slot]
	w.mu.Unlock()
	if !ok || stream.Epoch != epoch {
		return
	}
	if epoch != *decoderEpoch {
		if !hostio.ContainsIDR(frame) {
			if time.Since(*lastRequest) >= 500*time.Millisecond {
				*lastRequest = time.Now()
				requestVideoKeyframe(pc, track)
				s.sendWindowKeyframeRequest(slot, epoch)
			}
			return
		}
		*decoderEpoch = epoch
	}
	s.frameClock.mapFrame(pc, frame, time.Now())
	_ = s.out.write(hostio.VideoWindow, hostio.PackWindowFrame(slot, epoch, frame))
}

func (s *viewerSession) bindWindowChannel(dc *webrtc.DataChannel) {
	if !s.windowRemote.enabled {
		_ = dc.Close()
		return
	}
	dc.OnMessage(func(message webrtc.DataChannelMessage) {
		var msg hostio.WindowMessage
		if !message.IsString || len(message.Data) > hostio.WindowMessageLimit || json.Unmarshal(message.Data, &msg) != nil || !msg.ValidHostMessage() {
			return
		}
		switch msg.Kind {
		case "window-state":
			w := &s.windowRemote
			w.mu.Lock()
			prev := w.active
			next := make(map[uint8]hostio.WindowStream, len(msg.Streams))
			var changedSlots []uint8
			for _, st := range msg.Streams {
				next[st.Slot] = st
				if old, ok := prev[st.Slot]; !ok || old.Epoch != st.Epoch {
					changedSlots = append(changedSlots, st.Slot)
				}
			}
			w.state = msg
			w.active = next
			w.mu.Unlock()
			s.emitWindowMessage(msg)
			for _, slot := range changedSlots {
				s.requestWindowSlotKeyframe(slot)
			}
		case "window-list", "window-icons", "window-closed", "window-error", "window-stats":
			s.emitWindowMessage(msg)
		}
	})
	dc.OnClose(func() {
		w := &s.windowRemote
		w.mu.Lock()
		w.state = hostio.WindowMessage{Kind: "window-state", Available: false}
		w.active = nil
		w.mu.Unlock()
		s.emitWindowMessage(hostio.WindowMessage{Kind: "window-state", Available: false})
	})
}

func (s *viewerSession) emitWindowMessage(msg hostio.WindowMessage) {
	if data, err := json.Marshal(msg); err == nil {
		_ = s.out.write(hostio.WindowControl, data)
	}
}

func (s *viewerSession) sendWindowKeyframeRequest(slot uint8, epoch uint32) {
	dc := s.channels[hostio.WindowChannel]
	if !s.windowRemote.enabled || !s.isConnected || dc == nil || dc.ReadyState() != webrtc.DataChannelStateOpen {
		return
	}
	req := hostio.WindowMessage{
		Kind:  "window-keyframe",
		Slot:  slot,
		Epoch: epoch,
	}
	if !req.ValidRequest() {
		return
	}
	if body, err := json.Marshal(req); err == nil {
		_ = dc.SendText(string(body))
	}
}

func (s *viewerSession) requestWindowSlotKeyframe(slot uint8) {
	if s.pc == nil || slot < 1 || slot > hostio.WindowSlots {
		return
	}
	w := &s.windowRemote
	w.mu.Lock()
	active, hasActive := w.active[slot]
	w.mu.Unlock()
	if hasActive {
		// Reliable DataChannel fallback works even before Pion binds receiver.Track()
		// on the first RTP packet (when RTCP PLI would otherwise be a no-op).
		s.sendWindowKeyframeRequest(slot, active.Epoch)
	}
	wantWindow := hostio.WindowTrack(slot)
	wantMulti := ""
	if slot <= hostio.MultiScreenSlots {
		wantMulti = hostio.MultiScreenTrack(slot)
	}
	for _, receiver := range s.pc.GetReceivers() {
		if track := receiver.Track(); track != nil && (track.ID() == wantWindow || (wantMulti != "" && track.ID() == wantMulti)) {
			requestVideoKeyframe(s.pc, track)
			return
		}
	}
}

func (s *viewerSession) handleWindowCommand(cmd Command) {
	if cmd.Kind == "window-keyframe" {
		s.requestWindowSlotKeyframe(cmd.Slot)
		return
	}
	dc := s.channels[hostio.WindowChannel]
	if !s.windowRemote.enabled || !s.isConnected || dc == nil || dc.ReadyState() != webrtc.DataChannelStateOpen {
		if cmd.Kind == "window-list-request" {
			s.emitWindowMessage(hostio.WindowMessage{Kind: "window-error", ID: cmd.ID, Error: "被控端不支持单窗口远控"})
		} else if cmd.Kind == "window-open" {
			s.emitWindowMessage(hostio.WindowMessage{Kind: "window-error", WindowID: cmd.WindowID, Error: "被控端不支持单窗口远控"})
		}
		return
	}
	req := hostio.WindowMessage{
		Kind:       cmd.Kind,
		ID:         cmd.ID,
		Slot:       cmd.Slot,
		Epoch:      cmd.Epoch,
		WindowID:   cmd.WindowID,
		Width:      cmd.Width,
		Height:     cmd.Height,
		Paused:     cmd.Paused,
		KnownIcons: cmd.KnownIcons,
	}
	if !req.ValidRequest() {
		return
	}
	if body, err := json.Marshal(req); err == nil {
		_ = dc.SendText(string(body))
	}
}

func (s *viewerSession) allowsWindowInput(input hostio.Input) bool {
	if input.WindowEpoch == 0 {
		return true
	}
	w := &s.windowRemote
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, st := range w.active {
		if st.WindowID == input.TargetWindow && st.Epoch == input.WindowEpoch {
			return true
		}
	}
	return false
}
