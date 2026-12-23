// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4/pkg/media"
)

// A primary sample is staged and admitted synchronously before this returns.
func (s *hostSession) writeVideoSample(frame hostio.Frame, key bool) (bool, error) {
	peer := s.activePeer.Load()
	return writeSenderSample(peer, s.video, 0, media.Sample{Data: frame.Data, Duration: time.Second / time.Duration(s.activeFPS)}, key)
}
