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
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
)

const videoBandwidthPercent = 85

func bandwidthForVideo(bitrate int) int {
	return int((int64(bitrate)*100 + videoBandwidthPercent - 1) / videoBandwidthPercent)
}

func videoBitrate(estimate, ceiling int) int {
	return max(hostio.MinVideoBitrate, min(ceiling, int(int64(estimate)*videoBandwidthPercent/100)))
}

const (
	rttMinWindowSeconds = 60
	rttBaselineWarmup   = 2 * time.Second
)

// rttWindow tracks a 60-second sliding-window minimum RTT as the propagation
// baseline so sustained bottleneck queuing (>10 s) stays visible without losing
// the baseline, while still adapting if the path genuinely changes mid-session.
type rttWindow struct {
	firstSeen time.Time
	sec       [rttMinWindowSeconds]int64
	vals      [rttMinWindowSeconds]time.Duration
}

func (w *rttWindow) observe(now time.Time, rtt time.Duration) time.Duration {
	if rtt > 0 {
		if w.firstSeen.IsZero() {
			w.firstSeen = now
		}
		s := now.Unix()
		idx := int(((s % rttMinWindowSeconds) + rttMinWindowSeconds) % rttMinWindowSeconds)
		if w.sec[idx] != s || w.vals[idx] == 0 || rtt < w.vals[idx] {
			w.sec[idx] = s
			w.vals[idx] = rtt
		}
	}
	return w.min(now)
}

func (w *rttWindow) baselineReady(now time.Time) bool {
	return !w.firstSeen.IsZero() && now.Sub(w.firstSeen) >= rttBaselineWarmup
}

func (w *rttWindow) min(now time.Time) time.Duration {
	s := now.Unix()
	var best time.Duration
	for i := range w.vals {
		if w.vals[i] > 0 && s-w.sec[i] >= 0 && s-w.sec[i] < rttMinWindowSeconds {
			if best == 0 || w.vals[i] < best {
				best = w.vals[i]
			}
		}
	}
	return best
}

func qualityTarget(ceiling, encoded, initial int, estimateReceived bool) int {
	if !estimateReceived {
		// Do not carry the previous peer's rate into an unmeasured path.
		ceiling = min(ceiling, initial)
	}
	return max(hostio.MinVideoBitrate, min(ceiling, encoded))
}
