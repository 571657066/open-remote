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
	"encoding/binary"
	"sync"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// routeMedia serializes output from the active and staged peers. A staged
// peer cannot reach the renderer until a complete IDR has been received and
// activation writes it before any subsequent frames from the new peer.
type routeMedia struct {
	// Assembly time of the frames since the last assembleAverage (ms).
	assembleMu    sync.Mutex
	assembleTotal float64
	assembleCount int

	mu                sync.Mutex
	active, staged    *webrtc.PeerConnection
	previous          *webrtc.PeerConnection
	idr               []byte
	stagedFrame       []byte
	ready             chan struct{}
	awaitLiveIDR      bool
	awaitNative       bool
	awaitID           string
	awaitPhase        string
	liveReady         chan struct{}
	holdAudio         bool
	activeCodec       string
	out               *output
	meters            *videoCounters
	clock             *frameClock
	receiveTiming     bool
	lastReceiveSample time.Time
	firstPicture      func()
	displayFrame      func(string)
	allowDisplayFrame func(string) bool
	liveFrame         func(*webrtc.PeerConnection, string, string, []byte)
}

func (m *routeMedia) prepare(pc *webrtc.PeerConnection) (<-chan struct{}, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || m.active == nil || pc == m.active || m.staged != nil || m.previous != nil || m.awaitLiveIDR || m.holdAudio {
		return nil, false
	}
	m.staged = pc
	m.idr = nil
	m.ready = make(chan struct{}, 1)
	return m.ready, true
}

func (m *routeMedia) abort(pc *webrtc.PeerConnection) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.staged == pc {
		m.staged = nil
		m.idr = nil
		m.ready = nil
	}
}

func (m *routeMedia) activate(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || !hostio.ValidDisplayID(id) || m.staged != pc || len(m.idr) == 0 {
		return false
	}
	// The cached IDR needs its own transaction marker so a native renderer can
	// associate a presentation callback with this exact staged frame.
	frame := hostio.MarkRouteFrame(m.idr, id, "staged")
	if !m.writeVideo(frame) {
		return false
	}
	m.stagedFrame = frame
	m.previous, m.active = m.active, pc
	// The staged peer omitted intervening P-frames. Wait for a fresh IDR
	// before forwarding live deltas, which could reference those lost frames.
	m.awaitLiveIDR = true
	m.awaitNative = false
	m.awaitID, m.awaitPhase = id, "commit"
	m.holdAudio = true
	m.liveReady = make(chan struct{})
	m.staged = nil
	m.idr = nil
	m.ready = nil
	return true
}

// retryStaged reoffers the exact cached IDR only while the transaction is
// waiting for its native presentation. The session loop controls the retry
// cadence and calls stagedDisplayed on the matching native ACK.
func (m *routeMedia) retryStaged(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || pc != m.active || m.previous == nil || id != m.awaitID || m.awaitPhase != "commit" || len(m.stagedFrame) == 0 {
		return false
	}
	return m.writeVideo(m.stagedFrame)
}

func (m *routeMedia) stagedDisplayed(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || pc != m.active || m.previous == nil || id != m.awaitID || m.awaitPhase != "commit" || len(m.stagedFrame) == 0 {
		return false
	}
	m.stagedFrame = nil
	return true
}

// rollback keeps the old peer available until both sides confirm the switch.
// The caller must request a new IDR on the restored peer before expecting
// video to resume; deltas may depend on frames skipped during the handoff.
func (m *routeMedia) rollback(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || !hostio.ValidDisplayID(id) || m.previous != pc || m.awaitID != id {
		return false
	}
	m.active, m.previous = pc, nil
	m.stagedFrame = nil
	m.awaitLiveIDR = true
	m.awaitNative = false
	m.awaitID, m.awaitPhase = id, "rollback"
	m.holdAudio = true
	m.liveReady = make(chan struct{})
	return true
}

// rollbackPrepared handles a rollback before the staged peer was activated.
// Even though the old peer was still active, it waits for the transaction's
// fresh marked IDR and native confirmation before audio is resumed.
func (m *routeMedia) rollbackPrepared(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || !hostio.ValidDisplayID(id) || m.active != pc || m.previous != nil || m.awaitLiveIDR {
		return false
	}
	m.staged, m.idr, m.ready = nil, nil, nil
	m.stagedFrame = nil
	m.awaitLiveIDR, m.holdAudio = true, true
	m.awaitNative = false
	m.awaitID, m.awaitPhase = id, "rollback"
	m.liveReady = make(chan struct{})
	return true
}

func (m *routeMedia) finishRollback(pc *webrtc.PeerConnection, id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || m.active != pc || m.previous != nil || m.awaitLiveIDR || m.awaitNative || !m.holdAudio || m.awaitID != id || m.awaitPhase != "rollback" {
		return false
	}
	m.holdAudio = false
	return true
}

// liveFrameReady closes when the matching fresh IDR has been forwarded to
// the output. It does not mean that a native decoder has displayed it.
// Capture the channel before a possible rollback replaces the phase.
func (m *routeMedia) liveFrameReady(pc *webrtc.PeerConnection, id, phase string) <-chan struct{} {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || pc != m.active || id != m.awaitID || phase != m.awaitPhase {
		return nil
	}
	return m.liveReady
}

func (m *routeMedia) finalize(pc *webrtc.PeerConnection) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || m.active != pc || m.previous == nil || m.awaitLiveIDR || m.awaitNative {
		return false
	}
	m.previous = nil
	m.holdAudio = false
	return true
}

func (m *routeMedia) videoAV1(pc *webrtc.PeerConnection, format [8]byte, data []byte, first ...time.Time) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || pc != m.active || m.activeCodec != "" && m.activeCodec != hostio.CodecAV1 {
		return
	}
	m.meters.frames.Add(1)
	m.meters.bytes.Add(uint64(len(data)))
	frame, id := hostio.AV1DisplayFrame(data)
	if m.allowDisplayFrame != nil && !m.allowDisplayFrame(id) {
		return
	}
	payload := append(format[:], frame...)
	if m.writeVideoSample(hostio.VideoAV1, payload, first) && id != "" && m.displayFrame != nil {
		m.displayFrame(id)
	}
}

func (m *routeMedia) video(pc *webrtc.PeerConnection, data []byte) {
	m.videoForCodec(pc, "", data)
}

func (m *routeMedia) videoForCodec(pc *webrtc.PeerConnection, codec string, data []byte, first ...time.Time) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil {
		return
	}
	switch pc {
	case m.active:
		if codec != "" && m.activeCodec != "" && m.activeCodec != codec {
			return
		}
		// Count each complete access unit received from the active peer once,
		// before display gating. Locally reoffered cached IDRs never pass here.
		// Inactive peers are excluded, so this is encoded video payload rather
		// than combined wire usage during a parallel-route handoff.
		if hasPictureNAL(data) {
			if m.meters.frames.Add(1) == 1 && m.firstPicture != nil {
				m.firstPicture()
			}
		}
		m.meters.bytes.Add(uint64(len(data)))
		if m.awaitNative {
			id, phase := hostio.RouteFrameID(data)
			if hostio.ContainsIDR(data) && id == m.awaitID && phase == m.awaitPhase && m.writeVideo(data) && m.liveFrame != nil {
				m.liveFrame(pc, id, phase, data)
			}
			return
		}
		matched := false
		if m.awaitLiveIDR {
			id, phase := hostio.RouteFrameID(data)
			if !hostio.ContainsIDR(data) || id != m.awaitID || phase != m.awaitPhase {
				return
			}
			matched = true
		}
		// Staged IDRs, retries and transition frames must not be measured.
		if !m.awaitLiveIDR && m.previous == nil && m.clock != nil {
			m.clock.mapFrame(pc, data, time.Now())
		}
		written := false
		if !m.awaitLiveIDR && m.previous == nil && hasPictureNAL(data) {
			id := hostio.DisplayFrameID(data)
			if m.allowDisplayFrame != nil && !m.allowDisplayFrame(id) {
				return
			}
			written = m.writeVideoSample(hostio.Video, data, first)
			if written && id != "" && m.displayFrame != nil {
				m.displayFrame(id)
			}
		} else {
			written = m.writeVideo(data)
		}
		if written && matched {
			m.awaitLiveIDR = false
			m.awaitNative = true
			if m.liveReady != nil {
				close(m.liveReady)
			}
			if m.liveFrame != nil {
				m.liveFrame(pc, m.awaitID, m.awaitPhase, data)
			}
		}
	case m.staged:
		if hostio.ContainsIDR(data) {
			m.idr = append(m.idr[:0], data...)
			select {
			case m.ready <- struct{}{}:
			default:
			}
		}
	}
}

// Sample one frame per 250 ms. The timestamp is local to this viewer and is
// carried only over the private native IPC, never across machines.
// The header is written separately, without copying the compressed picture.
func (m *routeMedia) writeVideoSample(kind byte, data []byte, first []time.Time) bool {
	now := time.Now()
	if !m.receiveTiming || len(first) == 0 || first[0].IsZero() || now.Sub(m.lastReceiveSample) < 250*time.Millisecond || len(data)+8 > hostio.MaxFrame {
		return m.out.write(kind, data) == nil
	}
	age := now.Sub(first[0])
	clock := localMonotonicNS()
	if age < 0 || age > 10*time.Second || clock <= int64(age) {
		return m.out.write(kind, data) == nil
	}
	timedKind := hostio.VideoTimed
	if kind == hostio.VideoAV1 {
		timedKind = hostio.VideoAV1Timed
	}
	var header [13]byte
	header[0] = timedKind
	binary.BigEndian.PutUint32(header[1:5], uint32(len(data)+8))
	binary.BigEndian.PutUint64(header[5:], uint64(clock-int64(age)))
	m.out.mu.Lock()
	defer m.out.mu.Unlock()
	for _, part := range [][]byte{header[:], data} {
		n, err := m.out.writer.Write(part)
		if err != nil || n != len(part) {
			return false
		}
	}
	m.lastReceiveSample = now
	return true
}

// nativeDisplayed opens the live video gate only after the native renderer
// acknowledges the matching marked IDR, not merely after Go emitted it.
func (m *routeMedia) nativeDisplayed(pc *webrtc.PeerConnection, id, phase string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc == nil || m.active != pc || !m.awaitNative || m.awaitLiveIDR || id != m.awaitID || phase != m.awaitPhase {
		return false
	}
	m.awaitNative = false
	return true
}

func (m *routeMedia) audio(pc *webrtc.PeerConnection, data []byte) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc != nil && pc == m.active && !m.holdAudio {
		m.out.write(hostio.Audio, data)
	}
}

// withActive also fences data-channel callbacks against a concurrent media
// handoff, so an old reply cannot appear after the new peer becomes active.
func (m *routeMedia) withActive(pc *webrtc.PeerConnection, apply func()) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if pc != nil && pc == m.active {
		apply()
	}
}

// Caller holds mu, which also prevents old-peer output after activation.
func (m *routeMedia) writeVideo(data []byte) bool {
	if m.out.write(hostio.Video, data) != nil {
		return false
	}
	if id := hostio.DisplayFrameID(data); id != "" && m.displayFrame != nil {
		m.displayFrame(id)
	}
	return true
}

// noteAssemble records how long one frame took from its first packet to
// complete (any goroutine).
func (m *routeMedia) noteAssemble(d time.Duration) {
	m.assembleMu.Lock()
	m.assembleTotal += float64(d.Microseconds()) / 1000
	m.assembleCount++
	m.assembleMu.Unlock()
}

// assembleAverage returns the mean since the last call, then starts over.
func (m *routeMedia) assembleAverage() float64 {
	m.assembleMu.Lock()
	defer m.assembleMu.Unlock()
	if m.assembleCount == 0 {
		return 0
	}
	average := m.assembleTotal / float64(m.assembleCount)
	m.assembleTotal, m.assembleCount = 0, 0
	return average
}
