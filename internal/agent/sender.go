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
	"fmt"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

type senderFormat struct{ width, height, fps int }

func capSenderFPS(requested, source int) int {
	if source <= 0 || requested <= source {
		return requested
	}
	for _, fps := range []int{240, 165, 144, 120, 90, 60, 45, 30, 15} {
		if fps <= source {
			return fps
		}
	}
	return 15
}

func (s *hostSession) senderSourceFPS() int {
	for _, display := range s.displayList.Displays {
		if display.ID != s.displayList.Current {
			continue
		}
		// Prefer the selected output's mode. DWM's aggregate refresh can
		// describe a different Windows monitor.
		hz := display.RefreshMilliHz
		if display.CurrentMode != nil && display.CurrentMode.RefreshMilliHz > 0 {
			hz = display.CurrentMode.RefreshMilliHz
		}
		return (hz + 500) / 1000
	}
	return 0
}

func boundedSender(pc *webrtc.PeerConnection) *senderPacer {
	if entry, ok := senderPacers.Load(pc); ok {
		return entry.(*measuredPacer).bounded
	}
	return nil
}

func writeSenderSample(pc *webrtc.PeerConnection, track *webrtc.TrackLocalStaticSample, slot uint8, sample media.Sample, key bool) (bool, error) {
	pacer := boundedSender(pc)
	if pacer == nil {
		err := track.WriteSample(sample)
		return err == nil, err
	}
	if !pacer.beginVideo(time.Now(), slot, key) {
		return false, nil
	}
	err := track.WriteSample(sample)
	admitted := pacer.finishVideo(time.Now(), err == nil)
	return admitted, err
}

func (s *hostSession) updateSender(now time.Time) {
	if s.config.bitrateReportsForTest != nil || !s.connected || s.recovery.Timeout != nil {
		return
	}
	pc := s.activePeer.Load()
	entry, ok := senderPacers.Load(pc)
	if !ok {
		return
	}
	measured := entry.(*measuredPacer)
	pacer := measured.bounded
	if pacer == nil {
		return
	}
	age, needIDR, stats := pacer.state(now)
	s.requestSenderKey(now, needIDR)
	ceiling, _ := s.pathBitrate(s.qualityCeiling)
	// updatePath owns the selected route, including temporary unknown
	// ICE samples and an explicitly forced relay.
	measured.setCeiling(ceiling, s.pathName == "direct")
	if s.windowRemote.mainPaused {
		return
	}
	path := measured.senderPathVideoBudget()
	target := min(ceiling, path)
	if s.multiScreen.started {
		for _, rate := range s.multiScreen.rates[1:] {
			target -= rate
		}
		target = max(hostio.MinVideoBitrate, target)
	}
	if sum := s.windowRemote.activeRateSum(); sum > 0 {
		target = max(hostio.MinVideoBitrate, target-sum)
	}
	if !s.videoFormatReady || target <= 0 || s.pending != nil ||
		s.pendingVideo != nil || s.modePending != "" || s.codecChange != nil || s.displayPending != nil ||
		s.routeProbe != nil {
		return
	}
	s.adaptSender(now, target, ceiling, age, stats, measured)
}

func (s *hostSession) requestSenderKey(now time.Time, needed bool) {
	if !needed || s.captureFlow.paused || s.windowRemote.mainPaused || s.pendingVideo != nil {
		return
	}
	if p := boundedSender(s.activePeer.Load()); p != nil && !p.allowKey(now) {
		return
	}
	s.events.send(Event{Kind: "keyframe"})
}

func (s *hostSession) requestSenderFormat(format senderFormat) {
	s.automaticSequence++
	request := hostio.QualityMessage{Kind: "set-video", ID: fmt.Sprintf("v%x_%x", s.automaticNonce, s.automaticSequence),
		LimitWidth: format.width, LimitHeight: format.height, FPS: format.fps}
	s.startVideoFormat(request, true)
}
