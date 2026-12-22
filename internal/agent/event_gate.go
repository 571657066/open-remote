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
	"encoding/json"
	"sync"
	"sync/atomic"

	"github.com/pepedd864/open-remote/internal/logging"
	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

type eventWriter struct {
	mu  sync.Mutex
	out *json.Encoder
}

// Even generations accept input; odd generations represent an active switch.
type inputGate struct {
	recovering                                       bool                      // eventWriter.mu
	multiScreen                                      *hostio.MultiScreenLayout // eventWriter.mu
	windows                                          map[uint64]uint32         // eventWriter.mu
	generation                                       atomic.Uint64
	required                                         atomic.Value
	route                                            atomic.Value
	clipboardPaused                                  atomic.Bool
	viewOnly                                         atomic.Bool
	observe                                          atomic.Bool
	received, forwarded, rejected, fenced, pipeError atomic.Uint64
}

func (w *eventWriter) send(e Event) {
	logging.Event(e.Kind)
	w.mu.Lock()
	defer w.mu.Unlock()
	_ = w.out.Encode(e)
}

// The gate is checked while holding the same output lock as display-set.
// Otherwise a callback could check the old value, stall, and enqueue a stale
// pointer event after the capture worker had switched displays.
func (w *eventWriter) sendInput(e Event, gate *inputGate, generation uint64) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.sendInputLocked(e, gate, generation)
}

func (w *eventWriter) sendInputLocked(e Event, gate *inputGate, generation uint64) {
	required, _ := gate.required.Load().(string)
	route, _ := gate.route.Load().(string)
	if e.Input == nil ||
		e.Input.MultiScreenEpoch != 0 && (gate.multiScreen == nil || !gate.multiScreen.AcceptsInput(*e.Input)) ||
		e.Input.WindowEpoch != 0 && (gate.windows == nil || gate.windows[e.Input.TargetWindow] != e.Input.WindowEpoch) ||
		e.Input.DisplayEpoch != required || e.Input.RouteEpoch != route ||
		gate.generation.Load() != generation || (generation&1 != 0 || gate.viewOnly.Load() || gate.recovering) && e.Input.Kind != "release" {
		if gate.observe.Load() {
			gate.fenced.Add(1)
		}
		return
	}
	err := w.out.Encode(e)
	if gate.observe.Load() {
		if err == nil {
			gate.forwarded.Add(1)
		} else {
			gate.pipeError.Add(1)
		}
	}
}

func (w *eventWriter) setSecondDisplayViewOnly(gate *inputGate, enabled bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if gate.viewOnly.Swap(enabled) == enabled {
		return
	}
	// Invalidate callbacks already waiting for the output lock. Keep the
	// low bit reserved for the existing display and route switch fence.
	gate.generation.Add(2)
	if enabled {
		release := hostio.Input{Kind: "release"}
		_ = w.out.Encode(Event{Kind: "input", Input: &release})
	}
}

func (w *eventWriter) sendPeerInput(e Event, gate *inputGate, generation uint64, pc *webrtc.PeerConnection, active *atomic.Pointer[webrtc.PeerConnection]) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if active.Load() != pc {
		if gate.observe.Load() {
			gate.fenced.Add(1)
		}
		return
	}
	w.sendInputLocked(e, gate, generation)
}

func (w *eventWriter) releaseClosedPeer(pc *webrtc.PeerConnection, active *atomic.Pointer[webrtc.PeerConnection]) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if active.Load() != pc {
		return
	}
	release := hostio.Input{Kind: "release"}
	_ = w.out.Encode(Event{Kind: "input", Input: &release})
}

func (w *eventWriter) activatePeer(pc *webrtc.PeerConnection, active *atomic.Pointer[webrtc.PeerConnection]) {
	w.mu.Lock()
	active.Store(pc)
	w.mu.Unlock()
}

func (w *eventWriter) sendPeerEvent(e Event, pc *webrtc.PeerConnection, active *atomic.Pointer[webrtc.PeerConnection]) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if active.Load() == pc {
		_ = w.out.Encode(e)
	}
}

// This check shares the event output lock with route-release, so a request
// admitted before the gate closes precedes the worker's drain barrier.
func (w *eventWriter) sendPeerClipboard(e Event, pc *webrtc.PeerConnection, active *atomic.Pointer[webrtc.PeerConnection], gate *inputGate) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if active.Load() == pc && !gate.clipboardPaused.Load() {
		_ = w.out.Encode(e)
	}
}

func (w *eventWriter) setMultiScreenInput(gate *inputGate, layout *hostio.MultiScreenLayout) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if layout != nil {
		snapshot := *layout
		gate.multiScreen = &snapshot
	} else {
		gate.multiScreen = nil
	}
	gate.generation.Add(2)
	release := hostio.Input{Kind: "release"}
	_ = w.out.Encode(Event{Kind: "input", Input: &release})
}

func (w *eventWriter) setWindowInput(gate *inputGate, active map[uint64]uint32) {
	w.mu.Lock()
	defer w.mu.Unlock()
	gate.windows = active
}

// Serialize the synthetic release with input and invalidate queued callbacks
// on both edges, without reopening a display or route switch fence.
func (w *eventWriter) recoveryFence(gate *inputGate, recovering bool) {
	w.mu.Lock()
	defer w.mu.Unlock()
	gate.recovering = recovering
	gate.generation.Add(2)
	if recovering {
		_ = w.out.Encode(Event{Kind: "input", Input: &hostio.Input{Kind: "release"}})
	}
}
