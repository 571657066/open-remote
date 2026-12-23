// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"encoding/json"
	"math"
	"sync"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// frameClock estimates host-minus-viewer wall-clock offset. It never subtracts
// monotonic timestamps belonging to different machines. A fresh, consistent
// pair of probes is required after a peer switch or clock discontinuity.
type frameClock struct {
	mu         sync.Mutex
	peer       *webrtc.PeerConnection
	pending    time.Time
	measured   time.Time
	offsetUs   int64
	errorUs    int64
	consistent int
}

func (c *frameClock) begin(peer *webrtc.PeerConnection, dc *webrtc.DataChannel, now time.Time) {
	if peer == nil || dc == nil || dc.ReadyState() != webrtc.DataChannelStateOpen {
		return
	}
	c.mu.Lock()
	if c.peer != peer {
		c.peer, c.measured, c.consistent = peer, time.Time{}, 0
	}
	c.pending = now
	c.mu.Unlock()
	b, _ := json.Marshal(hostio.QualityMessage{Kind: "frame-clock-ping", ClockClientUs: now.UnixMicro()})
	_ = dc.SendText(string(b))
}

func (c *frameClock) observe(peer *webrtc.PeerConnection, m hostio.QualityMessage, now time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if peer != c.peer || c.pending.IsZero() || m.ClockClientUs != c.pending.UnixMicro() {
		return
	}
	start := c.pending
	c.pending = time.Time{}
	elapsed := now.Sub(start).Microseconds()
	wallElapsed := now.UnixMicro() - start.UnixMicro()
	hostElapsed := m.ClockHostSendUs - m.ClockHostRecvUs
	if elapsed < 0 || elapsed > 2_000_000 || abs64(wallElapsed-elapsed) > 2_000 ||
		m.ClockHostRecvUs < hostio.MinFrameUnixUs || m.ClockHostRecvUs > hostio.MaxFrameUnixUs ||
		m.ClockHostSendUs < hostio.MinFrameUnixUs || m.ClockHostSendUs > hostio.MaxFrameUnixUs || hostElapsed < 0 || m.ClockHostWorkUs < 0 ||
		abs64(hostElapsed-m.ClockHostWorkUs) > 2_000 || elapsed < m.ClockHostWorkUs {
		c.consistent = 0
		return
	}
	offset := ((m.ClockHostRecvUs - start.UnixMicro()) + (m.ClockHostSendUs - now.UnixMicro())) / 2
	// Half the network RTT bounds asymmetry under stable clocks. Include 1 ms
	// for conversion/quantization; a clock change between probes can still
	// make this estimate wrong.
	errorUs := (elapsed-m.ClockHostWorkUs)/2 + 1_000
	if errorUs > 250_000 {
		c.consistent = 0
		return
	}
	if c.measured.IsZero() || now.Sub(c.measured) > 5*time.Second || abs64(offset-c.offsetUs) > errorUs+c.errorUs {
		c.consistent = 1
	} else {
		c.consistent++
	}
	c.measured, c.offsetUs, c.errorUs = now, offset, errorUs
}

func (c *frameClock) mapFrame(peer *webrtc.PeerConnection, frame []byte, now time.Time) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if peer != c.peer || c.consistent < 2 || c.measured.IsZero() {
		return false
	}
	age := now.Sub(c.measured)
	if age < 0 || age > 5*time.Second || abs64((now.UnixMicro()-c.measured.UnixMicro())-age.Microseconds()) > 2_000 {
		return false
	}
	return hostio.MapFrameTiming(frame, func(t hostio.FrameTiming) (int64, uint32, bool) {
		local := t.TimeUs - c.offsetUs
		frameAge := now.UnixMicro() - local
		if local <= 0 || frameAge < -c.errorUs || frameAge > 10_000_000 {
			return 0, 0, false
		}
		return local, uint32(min(c.errorUs, math.MaxUint32)), true
	})
}

func abs64(n int64) int64 {
	if n < 0 {
		return -n
	}
	return n
}
