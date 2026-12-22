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
	"context"
	"fmt"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/routechannel"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

func (s *viewerSession) cleanupProbe() {
	if s.probe == nil {
		return
	}
	if s.probe.timer != nil {
		s.probe.timer.Stop()
	}
	if s.probe.cancel != nil {
		s.probe.cancel()
	}
	if s.probe.stage != nil {
		s.mediaOutput.abort(s.probe.stage.pc)
		_ = s.probe.stage.pc.Close()
	}
}

func (s *viewerSession) sendViewerTransaction() {
	if s.probe == nil || s.probe.txn == nil {
		return
	}
	outbound, ok := s.probe.txn.Retry()
	if !ok {
		return
	}
	if !s.probe.dropped && s.probe.dropKind == outbound.Message.Kind {
		s.probe.dropped = true
		s.out.event(Event{Kind: "route-test-dropped", ID: s.probe.id, State: outbound.Message.Kind})
		return
	}
	dc := s.probe.oldChannels["route-v1"]
	if outbound.Peer == hostio.RouteNew {
		dc = s.probe.channels["route-v1"]
	}
	_ = routechannel.Send(dc, outbound.Message)
}

func (s *viewerSession) requestProbeCancel() {
	if s.probe != nil && s.probe.commit && s.probe.txn == nil && s.probe.phase == "ready" {
		// The ready message precedes this request on the old ordered
		// channel, so the host may already have begun the transaction.
		s.probe.txn = hostio.NewViewerRouteTransaction(s.probe.id)
	}
	if s.probe != nil && s.probe.txn != nil {
		s.probe.txn.RequestRollback()
		s.sendViewerTransaction()
		return
	}
	if s.probe != nil && s.probe.phase != "aborting" {
		s.probe.phase = "cancelling"
		_ = routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe-cancel", Version: 1, ID: s.probe.id})
	}
}

func (s *viewerSession) probeReady() {
	if s.probe == nil || s.probe.phase != "probing" || s.probe.stage == nil || !s.probe.videoReady || s.probe.stage.pc.ConnectionState() != webrtc.PeerConnectionStateConnected || selectedRoute(s.probe.stage.pc).Route != "relay" {
		return
	}
	for _, label := range []string{"quality-v1", "display-v1", "route-v1"} {
		if s.probe.channels[label] == nil {
			return
		}
	}
	if s.accepted.Files && s.probe.channels["file-v1"] == nil {
		return
	}
	if s.accepted.Mode == sigproto.ModeControl && (s.probe.channels["input-v1"] == nil || s.probe.channels["motion-v1"] == nil) {
		return
	}
	if s.accepted.Clipboard && s.probe.channels["clipboard-v1"] == nil {
		return
	}
	if routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe-ready", Version: 1, ID: s.probe.id}) == nil {
		s.probe.phase = "ready"
	} else {
		s.requestProbeCancel()
	}
}

func (s *viewerSession) handleRoutePeerState(st viewerPeerState) error {
	if s.probe != nil && s.probe.stage != nil && st.peer == s.probe.stage.pc {
		if st.state == webrtc.PeerConnectionStateFailed || st.state == webrtc.PeerConnectionStateClosed {
			if s.probe.txn != nil {
				p := s.probe.txn.Phase()
				if p == "wait-done" || p == "wait-complete" || p == "wait-final-received" {
					return fmt.Errorf("中继在提交期间断开，路由状态未知")
				}
			}
			s.requestProbeCancel()
		} else if st.state == webrtc.PeerConnectionStateConnected {
			s.probeReady()
		}
	}
	return nil
}

func (s *viewerSession) handleRouteChannelOpen(opened peerChannel) {
	if s.probe != nil && s.probe.stage != nil && opened.peer == s.probe.stage.pc {
		s.probe.channels[opened.channel.Label()] = opened.channel
		s.probeReady()
	}
}

func (s *viewerSession) handleRouteCommand(cmd Command) {
	switch cmd.Kind {
	case "route-break-both-test":
		if s.allowProbe && s.probe != nil && s.probe.commit && s.probe.id == cmd.ID && s.probe.stage != nil {
			_ = s.probe.oldPC.Close()
			_ = s.probe.stage.pc.Close()
		}
	case "route-break-test":
		if s.allowProbe && s.probe != nil && s.probe.commit && s.probe.id == cmd.ID && s.probe.stage != nil {
			_ = s.probe.stage.pc.Close()
			s.requestProbeCancel()
		}
	case "route-cancel-test":
		if s.allowProbe && s.probe != nil && s.probe.commit && s.probe.id == cmd.ID {
			s.requestProbeCancel()
		}
	case "route-displayed":
		if !s.allowProbe || s.probe == nil || s.probe.txn == nil || cmd.ID != s.probe.id {
			return
		}
		if cmd.Phase == "staged" {
			if s.probe.txn.Phase() == "wait-staged-display" && s.probe.stage != nil && s.mediaOutput.stagedDisplayed(s.probe.stage.pc, cmd.ID) {
				s.probe.txn.StagedDisplayed(cmd.ID)
			}
		} else if s.probe.txn.Displayed(cmd.ID, cmd.Phase) {
			peer := s.probe.oldPC
			if cmd.Phase == "commit" && s.probe.stage != nil {
				peer = s.probe.stage.pc
			}
			if !s.mediaOutput.nativeDisplayed(peer, cmd.ID, cmd.Phase) {
				s.requestProbeCancel()
			}
		}
		s.sendViewerTransaction()
	case "route-probe", "route-commit-test":
		if !s.allowProbe || s.probe != nil || !hostio.ValidDisplayID(cmd.ID) || s.seenProbeIDs[cmd.ID] || len(s.seenProbeIDs) >= 1024 || selectedRoute(s.pc).Route != "direct" || s.uploading {
			return
		}
		s.displayMu.Lock()
		displayBusy := s.displayPendingID != ""
		s.displayMu.Unlock()
		if displayBusy {
			return
		}
		phase := ""
		if cmd.Kind == "route-commit-test" {
			phase = "commit"
		}
		if routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe", Version: 1, ID: cmd.ID, Phase: phase}) != nil {
			return
		}
		s.seenProbeIDs[cmd.ID] = true
		s.probe = &viewerRouteProbe{id: cmd.ID, phase: "offer", channels: make(map[string]*webrtc.DataChannel), timer: time.NewTimer(25 * time.Second), commit: phase == "commit", oldPC: s.pc, oldChannels: s.channels, dropKind: cmd.Phase}
		s.probeTimeout = s.probe.timer.C
	}
}

func (s *viewerSession) handleRouteMessage(incoming viewerRouteMessage) {
	message := incoming.message
	if !s.allowProbe || s.probe == nil || message.Version != 1 || message.ID != s.probe.id {
		return
	}
	if s.probe.commit && s.probe.txn == nil && s.probe.phase == "ready" && incoming.peer == s.probe.oldPC && message.Kind == "commit-prepare" {
		s.probe.txn = hostio.NewViewerRouteTransaction(s.probe.id)
	}
	if s.probe.txn != nil && (strings.HasPrefix(message.Kind, "commit-") || strings.HasPrefix(message.Kind, "rollback")) {
		peer := hostio.RoutePeer(0)
		if incoming.peer == s.probe.oldPC {
			peer = hostio.RouteOld
		} else if s.probe.stage != nil && incoming.peer == s.probe.stage.pc {
			peer = hostio.RouteNew
		}
		if peer == 0 {
			return
		}
		if message.Kind == "rollback" {
			s.probe.errorText = message.Error
		}
		action := s.probe.txn.Receive(peer, message)
		switch action {
		case hostio.RouteActivate:
			ok := s.probe.stage != nil && s.mediaOutput.activate(s.probe.stage.pc, s.probe.id)
			s.probe.mediaActivated = ok
			s.probe.txn.LocalActivated(ok)
			if ok {
				s.out.event(Event{Kind: "route-staged", ID: s.probe.id})
			}
		case hostio.RouteRestore:
			ok := s.probe.oldPC.ConnectionState() == webrtc.PeerConnectionStateConnected
			if ok {
				if s.probe.mediaActivated {
					ok = s.mediaOutput.rollback(s.probe.oldPC, s.probe.id)
				} else {
					ok = s.mediaOutput.rollbackPrepared(s.probe.oldPC, s.probe.id)
				}
			}
			s.probe.txn.LocalRestored(ok)
			if !ok {
				s.out.event(Event{Kind: "route-commit-done", ID: s.probe.id, Error: "旧连接恢复状态未知", Fatal: true})
			}
		case hostio.RouteFinalize:
			committing := s.probe.txn.Phase() == "finalizing"
			ok := false
			if committing {
				ok = s.probe.stage != nil && s.probe.stage.pc.ConnectionState() == webrtc.PeerConnectionStateConnected && selectedRoute(s.probe.stage.pc).Route == "relay" && s.mediaOutput.finalize(s.probe.stage.pc)
				if ok {
					s.pc, s.channels = s.probe.stage.pc, s.probe.channels
					s.sendAWDLRisk(s.channels["quality-v1"])
					s.syncCursorSubscription()
				}
			} else {
				ok = s.mediaOutput.finishRollback(s.probe.oldPC, s.probe.id)
			}
			if ok {
				s.routeEpoch = s.probe.id
			} else {
				s.out.event(Event{Kind: "route-commit-done", ID: s.probe.id, Error: "连接状态未知", Fatal: true})
			}
			s.probe.txn.LocalFinalized(ok)
		}
		if s.probe.txn.Phase() == "committed" || s.probe.txn.Phase() == "rolled-back" {
			committed := s.probe.txn.Phase() == "committed"
			id, reason, stage := s.probe.id, s.probe.errorText, s.probe.stage
			if s.probe.timer != nil {
				s.probe.timer.Stop()
				s.probeTimeout = nil
			}
			if committed {
				s.peers = append(s.peers, stage.pc)
			} else {
				if s.probe.cancel != nil {
					s.probe.cancel()
				}
				if stage != nil {
					_ = stage.pc.Close()
				}
			}
			s.probe = nil
			s.out.event(Event{Kind: "route-commit-done", ID: id, Error: reason, Route: selectedRoute(s.pc).Route})
			return
		}
		s.sendViewerTransaction()
		return
	}
	if incoming.peer != s.probe.oldPC {
		return
	}
	switch {
	case message.Kind == "probe-rejected" && s.probe.phase == "offer":
		kind := "route-probe-done"
		if s.probe.commit {
			kind = "route-commit-done"
		}
		s.probe.timer.Stop()
		s.probeTimeout = nil
		s.probe = nil
		s.out.event(Event{Kind: kind, ID: message.ID, Error: message.Error})
	case message.Kind == "sdp" && message.Phase == "offer" && s.probe.phase == "offer":
		sdp, done, e := s.probe.offer.Add(message)
		if e != nil {
			s.requestProbeCancel()
			return
		}
		if done {
			if !hostio.LoopbackRouteSDP(sdp) {
				s.requestProbeCancel()
				return
			}
			s.probe.phase = "building"
			stageCtx, stopStage := context.WithCancel(s.ctx)
			s.probe.cancel = stopStage
			s.probe.ctx = stageCtx
			id := s.probe.id
			go func() {
				stage, e := buildViewerStage(stageCtx, s.includeLoopback, s.allowProbe, s.accepted, sdp, s.mediaOutput, s.handleChannel, func(peer *webrtc.PeerConnection, state webrtc.PeerConnectionState) {
					select {
					case s.states <- viewerPeerState{peer, state}:
					case <-stageCtx.Done():
					}
				})
				if stageCtx.Err() != nil {
					if stage != nil {
						s.mediaOutput.abort(stage.pc)
						_ = stage.pc.Close()
					}
					return
				}
				select {
				case s.probeResults <- viewerStageResult{id, stage, e}:
				case <-stageCtx.Done():
					if stage != nil {
						s.mediaOutput.abort(stage.pc)
						_ = stage.pc.Close()
					}
				}
			}()
		}
	case message.Kind == "probe-abort":
		if s.probe.phase != "aborting" && s.probe.phase != "blocked" {
			if s.probe.timer != nil {
				s.probe.timer.Stop()
				s.probe.timer = nil
			}
			s.probeTimeout = nil
			if s.probe.cancel != nil {
				s.probe.cancel()
				s.probe.cancel = nil
			}
			if s.probe.stage != nil {
				s.mediaOutput.abort(s.probe.stage.pc)
				_ = s.probe.stage.pc.Close()
				s.probe.stage = nil
			}
			s.probe.phase = "aborting"
			s.routeEpoch = s.probe.id
		}
		_ = routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe-abort-ack", Version: 1, ID: s.probe.id})
	case message.Kind == "probe-blocked" && s.probe.phase == "aborting":
		s.probe.phase = "blocked"
		kind := "route-probe-done"
		if s.probe.commit {
			kind = "route-commit-done"
		}
		s.out.event(Event{Kind: kind, ID: s.probe.id, Error: message.Error, Fatal: true})
	case message.Kind == "probe-done" && s.probe.phase == "aborting":
		id := s.probe.id
		kind := "route-probe-done"
		if s.probe.commit {
			kind = "route-commit-done"
		}
		s.probe = nil
		s.out.event(Event{Kind: kind, ID: id, Error: message.Error, Route: selectedRoute(s.pc).Route})
	}
}

func (s *viewerSession) handleProbeStageResult(result viewerStageResult) {
	if s.probe == nil || s.probe.id != result.id || s.probe.phase != "building" {
		if result.stage != nil {
			s.mediaOutput.abort(result.stage.pc)
			_ = result.stage.pc.Close()
		}
		return
	}
	if result.err != nil {
		s.requestProbeCancel()
		return
	}
	s.probe.stage = result.stage
	s.probe.phase = "probing"
	if routechannel.SendSDP(s.channels["route-v1"], result.id, "answer", result.stage.answer) != nil {
		s.requestProbeCancel()
		return
	}
	go func(id string, stage *viewerRouteStage, stageCtx context.Context) {
		select {
		case <-stage.videoReady:
			select {
			case s.probeVideo <- viewerStageResult{id: id, stage: stage}:
			case <-stageCtx.Done():
			}
		case <-stageCtx.Done():
		}
	}(result.id, result.stage, s.probe.ctx)
	s.probeReady()
}

func (s *viewerSession) handleProbeVideoReady(ready viewerStageResult) {
	if s.probe != nil && s.probe.id == ready.id && s.probe.stage == ready.stage {
		s.probe.videoReady = true
		s.probeReady()
	}
}

func (s *viewerSession) handleRouteFrame(frame viewerRouteFrame) {
	if s.probe != nil && s.probe.txn != nil && frame.id == s.probe.id && ((frame.phase == "commit" && s.probe.stage != nil && frame.peer == s.probe.stage.pc) || (frame.phase == "rollback" && frame.peer == s.probe.oldPC)) && s.probe.txn.ObserveFrame(frame.data) {
		s.out.event(Event{Kind: "route-frame", ID: frame.id, State: frame.phase})
	}
}

func (s *viewerSession) handleProbeTimeout() {
	s.probeTimeout = nil
	if s.probe != nil && s.probe.txn != nil {
		s.out.event(Event{Kind: "route-waiting", ID: s.probe.id, Error: "连接切换仍在等待确认，状态未知"})
	}
	s.requestProbeCancel()
}

func (s *viewerSession) tickRouteProbe() {
	if s.probe != nil && s.probe.txn != nil && s.probe.txn.Phase() == "wait-staged-display" && s.probe.stage != nil {
		// A drawable can be temporarily unavailable or skipped. Reoffer
		// the same IDR; only a native presentation ACK advances us.
		s.mediaOutput.retryStaged(s.probe.stage.pc, s.probe.id)
	}
	if s.probe != nil && s.probe.txn != nil {
		s.sendViewerTransaction()
	} else if s.probe != nil && s.probe.phase == "aborting" {
		_ = routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe-abort-ack", Version: 1, ID: s.probe.id})
	} else if s.probe != nil && s.probe.phase == "cancelling" {
		_ = routechannel.Send(s.channels["route-v1"], hostio.RouteMessage{Kind: "probe-cancel", Version: 1, ID: s.probe.id})
	}
}
