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

import "time"

// Pause submissions before encoding so a backed-up pacer can drain without
// breaking codec references. Keep capturing the latest desktop image.
type captureFlow struct {
	highSince time.Time
	paused    bool
	pauses    int
}

func (f *captureFlow) update(now time.Time, queueMs float64) bool {
	return f.updateAt(now, queueMs, 150)
}

func (f *captureFlow) updateAt(now time.Time, queueMs, pauseMS float64) (changed bool) {
	if f.paused {
		if queueMs > 35 {
			return false
		}
		f.highSince, f.paused = time.Time{}, false
		return true
	}
	if queueMs < pauseMS {
		f.highSince = time.Time{}
	} else if f.highSince.IsZero() {
		f.highSince = now
	} else if now.Sub(f.highSince) >= 25*time.Millisecond {
		f.paused = true
		f.pauses++
		return true
	}
	return false
}

func (s *hostSession) updateCaptureFlow() {
	if s.windowRemote.mainPaused {
		return
	}
	enabled := s.videoState.CaptureFlow
	if !enabled && !s.captureFlow.paused {
		return
	}
	var ms float64
	recovering, needIDR := false, false
	pauseMS := 80.0
	now := time.Now()
	if enabled && s.routeProbe == nil && s.displayPending == nil && s.pendingVideo == nil && s.modePending == "" {
		if entry, ok := senderPacers.Load(s.activePeer.Load()); ok {
			age, cut, queue := entry.(*measuredPacer).bounded.state(now)
			needIDR = cut
			recovering = queue.Recovering
			ms = float64(age.Microseconds()) / 1000
		}
	}
	changed := false
	if recovering {
		if !s.captureFlow.paused {
			s.captureFlow.paused = true
			s.captureFlow.pauses++
			changed = true
		}
	} else {
		changed = s.captureFlow.updateAt(now, ms, pauseMS)
	}
	if changed {
		kind := "video-resume"
		if s.captureFlow.paused {
			kind = "video-pause"
		}
		s.events.send(Event{Kind: kind})
	}
	s.requestSenderKey(now, needIDR)
	// Verify even a lone large frame and resume an idle source without
	// relying on another video callback.
	if (s.captureFlow.paused || !s.captureFlow.highSince.IsZero() || ms > 0) && s.flowWake == nil {
		s.flowWake = time.After(20 * time.Millisecond)
	}
}
