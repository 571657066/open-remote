// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"strings"
	"sync/atomic"
	"time"

	"github.com/pepedd864/open-remote/internal/logging"
)

type hostDiagnostics struct {
	log            *logging.Session
	change, reason string
	feedback       *videoFeedback
	totals         logging.Totals
	rtt            atomic.Int64
	rttBusy        atomic.Bool
}

func (d *hostDiagnostics) begin() { d.log = logging.NewSession(time.Now()) }

func (d *hostDiagnostics) collect() {
	if v := d.feedback; v != nil {
		d.totals.Frames += v.frames.Load()
		d.totals.Bytes += v.pacedBytes.Load()
		d.totals.Over50 += v.over50.Load()
		d.totals.Over100 += v.over100.Load()
		d.feedback = nil
	}
}

func (s *hostSession) sampleDiagnostics(periodic bool) {
	d := &s.diag
	if d.log == nil || !s.connected {
		return
	}
	pc := s.activePeer.Load()
	if pc == nil {
		return
	}
	if p, ok := senderPacers.Load(pc); ok {
		v := &p.(*measuredPacer).feedback
		if d.feedback != nil && d.feedback != v {
			d.collect()
			d.change = "peer_switch"
		}
		d.feedback = v
	}
	ice := pc.SCTP().Transport().ICETransport()
	if pair, err := ice.GetSelectedCandidatePair(); err == nil && pair != nil && pair.Local != nil && pair.Remote != nil {
		d.log.Route(time.Now(), pair.Local.Typ.String(), pair.Remote.Typ.String(), pair.Local.Protocol.String(), pair.Local.Address, d.change)
		d.change = ""
	}
	if periodic {
		// The stats call waits for Pion's ICE loop, which can be busy with a
		// relay round trip. Never hold up pictures for it: log the last value.
		if d.rttBusy.CompareAndSwap(false, true) {
			go func() {
				defer d.rttBusy.Store(false)
				ms := 0
				if stats, ok := ice.GetSelectedCandidatePairStats(); ok && stats.CurrentRoundTripTime > 0 {
					ms = max(1, int(stats.CurrentRoundTripTime*1000+.5))
				}
				d.rtt.Store(int64(ms))
			}()
		}
		d.log.Sample(int(d.rtt.Load()), peerLoss(pc))
	}
}

func (s *hostSession) endDiagnostics(err error) {
	d := &s.diag
	if d.log == nil {
		return
	}
	d.collect()
	d.totals.Width, d.totals.Height = s.videoState.Width, s.videoState.Height
	d.totals.Codec, d.totals.Encoder = s.videoCodec, s.videoState.EncoderBackend
	if d.totals.Encoder == "" && strings.Contains(s.videoState.Encoder, "VideoToolbox") {
		d.totals.Encoder = "videotoolbox"
	}
	if d.reason == "" {
		switch {
		case !s.connected:
			d.reason = "setup_failed"
		case err != nil:
			d.reason = "error"
		default:
			d.reason = "remote_close"
		}
	}
	d.totals.Reason = d.reason
	d.log.End(time.Now(), d.totals)
}
