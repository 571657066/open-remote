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
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/routechannel"
	"github.com/pion/webrtc/v4"
)

func (s *hostSession) cleanupRouteProbe() {
	if s.routeProbe == nil {
		return
	}
	if s.routeProbe.cancel != nil {
		s.routeProbe.cancel()
	}
	if s.routeProbe.timer != nil {
		s.routeProbe.timer.Stop()
	}
	if s.routeProbe.stage != nil {
		_ = s.routeProbe.stage.pc.Close()
	}
}

func (s *hostSession) sendHostRoute(dc *webrtc.DataChannel, message hostio.RouteMessage) {
	if !s.routeMessageDropped && s.config.ExperimentalRouteDropOnce == message.Kind {
		s.routeMessageDropped = true
		s.events.send(Event{Kind: "route-test-dropped", ID: message.ID, Code: message.Kind})
		return
	}
	_ = routechannel.Send(dc, message)
}

func (s *hostSession) sendHostTransaction() {
	if s.routeProbe == nil || s.routeProbe.txn == nil {
		return
	}
	outbound, ok := s.routeProbe.txn.Retry()
	if !ok {
		return
	}
	dc := s.controls.route
	if outbound.Peer == hostio.RouteNew {
		if s.routeProbe.stage == nil {
			return
		}
		dc = s.routeProbe.stage.controls.route
	}
	if outbound.Message.Kind == "rollback" {
		outbound.Message.Error = s.routeProbe.errorText
	}
	s.sendHostRoute(dc, outbound.Message)
}

func (s *hostSession) restoreHostTransaction(reason string) {
	if s.routeProbe == nil || s.routeProbe.txn == nil {
		return
	}
	if s.routeProbe.txn.Phase() != "restoring" && s.routeProbe.txn.Rollback() != hostio.RouteRestore {
		return
	}
	s.routeProbe.errorText = reason
	ok := s.pc.ConnectionState() == webrtc.PeerConnectionStateConnected
	if ok && s.routeProbe.activated {
		if s.files != nil {
			ok = s.files.rollback(s.pc)
		}
		if ok {
			s.events.activatePeer(s.pc, &s.activePeer)
			s.video, s.audio = s.routeProbe.oldVideo, s.routeProbe.oldAudio
			s.routeProbe.activated = false
		}
	}
	s.routeProbe.txn.LocalRestored(ok)
	if ok {
		s.events.send(Event{Kind: "keyframe"})
		s.sendHostTransaction()
	}
}

func (s *hostSession) abortProbe(reason string) {
	if s.routeProbe == nil || s.routeProbe.phase == "aborting" {
		return
	}
	if s.routeProbe.txn != nil {
		if s.routeProbe.timer != nil {
			s.routeProbe.timer.Stop()
			s.routeProbe.timer = nil
		}
		s.routeTimeout = nil
		s.restoreHostTransaction(reason)
		if p := s.routeProbe.txn.Phase(); p == "wait-done-ack" || p == "finalizing" || p == "wait-complete-ack" {
			s.events.send(Event{Kind: "route-waiting", ID: s.routeProbe.id, Error: "提交确认未完成，连接状态未知"})
		}
		return
	}
	if s.routeProbe.phase == "releasing" {
		s.routeProbe.releaseUnconfirmed = true
	}
	s.routeProbe.phase, s.routeProbe.errorText = "aborting", reason
	if s.routeProbe.timer != nil {
		s.routeProbe.timer.Stop()
		s.routeProbe.timer = nil
	}
	s.routeTimeout = nil
	if s.routeProbe.cancel != nil {
		s.routeProbe.cancel()
		s.routeProbe.cancel = nil
	}
	if s.routeProbe.stage != nil {
		_ = s.routeProbe.stage.pc.Close()
		s.routeProbe.stage = nil
	}
	// Failure to deliver/acknowledge leaves input and files gated.
	_ = routechannel.Send(s.controls.route, hostio.RouteMessage{Kind: "probe-abort", Version: 1, ID: s.routeProbe.id, Error: reason})
}

func (s *hostSession) handleRoutePeerState(state peerState) error {
	if s.routeProbe != nil && s.routeProbe.stage != nil && state.peer == s.routeProbe.stage.pc && (state.state == webrtc.PeerConnectionStateFailed || state.state == webrtc.PeerConnectionStateClosed) {
		if s.routeProbe.txn != nil {
			p := s.routeProbe.txn.Phase()
			if p == "wait-done-ack" || p == "finalizing" || p == "wait-complete-ack" {
				return fmt.Errorf("中继在提交后断开，路由状态未知")
			}
		}
		s.abortProbe("备路连接失败")
	}
	return nil
}

func (s *hostSession) handleRouteCommand(data []byte) {
	var routeReply hostio.RouteMessage
	if !s.config.ExperimentalRouteProbe || json.Unmarshal(data, &routeReply) != nil {
		return
	}
	switch routeReply.Kind {
	case "route-worker-ready":
		s.routeWorkerReady = true
		s.routeClipboardBarrier = routeReply.ClipboardBarrier
		s.events.send(Event{Kind: "route-probe-worker-ready"})
	case "route-released":
		if s.routeProbe != nil && s.routeProbe.phase == "releasing" && routeReply.ID == s.routeProbe.id {
			if routeReply.Error != "" {
				s.abortProbe("无法释放输入")
			} else {
				s.routeProbe.phase = "building"
				stageCtx, stopStage := context.WithCancel(s.ctx)
				s.routeProbe.cancel = stopStage
				id := s.routeProbe.id
				go func() {
					stage, e := buildHostStage(stageCtx, id, s.config, s.videoCodec, s.approved, s.profile, s.events, &s.inputState, &s.activePeer, s.files, s.notice, s.states)
					if stageCtx.Err() != nil {
						if stage != nil {
							_ = stage.pc.Close()
						}
						return
					}
					select {
					case s.routeResults <- hostStageResult{id: id, stage: stage, err: e}:
					case <-stageCtx.Done():
						if stage != nil {
							_ = stage.pc.Close()
						}
					}
				}()
			}
		}
	}
}

func (s *hostSession) handleRouteRequest(incoming peerRoute) error {
	if !s.config.ExperimentalRouteProbe || incoming.message.Version != 1 || !hostio.ValidDisplayID(incoming.message.ID) {
		return nil
	}
	message := incoming.message
	if s.routeProbe != nil && s.routeProbe.txn != nil && message.ID == s.routeProbe.id {
		peer := hostio.RoutePeer(0)
		if incoming.peer == s.pc {
			peer = hostio.RouteOld
		} else if s.routeProbe.stage != nil && incoming.peer == s.routeProbe.stage.pc {
			peer = hostio.RouteNew
		}
		if peer == 0 {
			return nil
		}
		if peer == hostio.RouteOld && message.Kind == "probe-cancel" {
			s.restoreHostTransaction("备路准备已取消")
			s.sendHostTransaction()
			return nil
		}
		action := s.routeProbe.txn.Receive(peer, message)
		switch action {
		case hostio.RouteActivate:
			ok := s.routeProbe.stage != nil && s.routeProbe.stage.pc.ConnectionState() == webrtc.PeerConnectionStateConnected && route(s.routeProbe.stage.pc) == "relay"
			if ok && s.files != nil {
				ok = s.files.activate(s.routeProbe.stage.pc)
			}
			if ok {
				s.routeProbe.oldVideo, s.routeProbe.oldAudio = s.video, s.audio
				s.video, s.audio = s.routeProbe.stage.video, s.routeProbe.stage.audio
				s.events.activatePeer(s.routeProbe.stage.pc, &s.activePeer)
				s.routeProbe.activated = true
				s.events.send(Event{Kind: "keyframe"})
			}
			if s.routeProbe.txn.LocalActivated(ok) == hostio.RouteRestore {
				s.restoreHostTransaction("备路激活失败")
			}
		case hostio.RouteRestore:
			s.restoreHostTransaction("备路切换已取消")
		case hostio.RouteFinalize:
			// The final gate release happens only on the viewer's next ACK.
			ok := s.pc.ConnectionState() == webrtc.PeerConnectionStateConnected
			if s.routeProbe.txn.Phase() == "finalizing" {
				ok = s.routeProbe.stage != nil && s.routeProbe.stage.pc.ConnectionState() == webrtc.PeerConnectionStateConnected
			}
			s.routeProbe.txn.LocalFinalized(ok)
		case hostio.RouteCloseUnused:
			id, tx, stage := s.routeProbe.id, s.routeProbe.txn, s.routeProbe.stage
			committed := tx.Phase() == "committed"
			ok := true
			if s.files != nil {
				if committed {
					ok = s.files.finalize(stage.pc)
				} else if s.routeProbe.oldVideo != nil {
					ok = s.files.finishRollback(s.pc)
				} else {
					ok = s.files.abort()
				}
			}
			if !ok {
				return fmt.Errorf("路由门控状态未知")
			}
			s.inputState.route.Store(id)
			s.inputState.generation.Add(1)
			s.lastTransaction = tx
			if s.routeProbe.timer != nil {
				s.routeProbe.timer.Stop()
				s.routeTimeout = nil
			}
			if committed {
				old := s.pc
				s.pc, s.controls = stage.pc, stage.controls
				s.updatePath()
				s.quality, s.display, s.launch, s.clipboard, s.bitrateReports = s.controls.quality, s.controls.display, s.controls.launch, s.controls.clipboard, stage.reports
				// Do not apply a measurement from the previous path to the
				// newly committed peer while waiting for its first report.
				s.estimateReceived = s.config.bitrateReportsForTest == nil
				s.qualityOpen = s.quality.ReadyState() == webrtc.DataChannelStateOpen
				s.announce()
				if hostio.ValidDisplayList(s.displayList) {
					s.sendDisplay(s.displayList)
				}
				s.routeProbe.stage = nil
				s.routeProbe = nil
				s.inputState.clipboardPaused.Store(false)
				if msg, yes := tx.Retry(); yes {
					s.sendHostRoute(s.controls.route, msg.Message)
				}
				_ = old.Close()
			} else {
				if s.routeProbe.cancel != nil {
					s.routeProbe.cancel()
				}
				if stage != nil {
					_ = stage.pc.Close()
				}
				s.routeProbe = nil
				s.inputState.clipboardPaused.Store(false)
				if msg, yes := tx.Retry(); yes {
					s.sendHostRoute(s.controls.route, msg.Message)
				}
			}
			return nil
		}
		s.sendHostTransaction()
		return nil
	}
	if incoming.peer != s.pc {
		return nil
	}
	if s.lastTransaction != nil && message.ID != "" && ((s.lastTransaction.Phase() == "committed" && message.Kind == "commit-complete-ack") || (s.lastTransaction.Phase() == "rolled-back" && message.Kind == "rollback-complete-ack")) {
		if reply, ok := s.lastTransaction.Retry(); ok && reply.Message.ID == message.ID {
			s.sendHostRoute(s.controls.route, reply.Message)
			return nil
		}
	}
	if message.Kind == "probe-abort-ack" && s.lastRouteOutcome.ID == message.ID && s.lastRouteOutcome.Kind == "probe-done" {
		_ = routechannel.Send(s.controls.route, s.lastRouteOutcome)
		return nil
	}
	if message.Kind == "probe" {
		if s.routeProbe != nil && s.routeProbe.id == message.ID {
			return nil
		}
		if (message.Phase != "" && message.Phase != "commit") || s.routeProbe != nil || s.seenRouteIDs[message.ID] || len(s.seenRouteIDs) >= 1024 || !s.connected || route(s.pc) != "direct" || !s.routeWorkerReady || (s.approved.Clipboard && !s.routeClipboardBarrier) || s.pending != nil || s.pendingVideo != nil || s.displayPending != nil || s.controls.route == nil || s.controls.route.ReadyState() != webrtc.DataChannelStateOpen || (s.files != nil && !s.files.prepare()) {
			_ = routechannel.Send(s.controls.route, hostio.RouteMessage{Kind: "probe-rejected", Version: 1, ID: message.ID, Error: "当前无法准备备路"})
			return nil
		}
		s.inputState.clipboardPaused.Store(true)
		s.inputState.generation.Add(1)
		s.seenRouteIDs[message.ID] = true
		s.routeProbe = &hostRouteProbe{id: message.ID, phase: "releasing", timer: time.NewTimer(20 * time.Second), commit: message.Phase == "commit"}
		s.routeTimeout = s.routeProbe.timer.C
		s.events.send(Event{Kind: "route-release", ID: message.ID})
		return nil
	}
	if s.routeProbe == nil || message.ID != s.routeProbe.id {
		return nil
	}
	switch {
	case message.Kind == "sdp" && message.Phase == "answer" && s.routeProbe.phase == "answer":
		sdp, done, e := s.routeProbe.answer.Add(message)
		if e != nil {
			s.abortProbe("备路协商数据无效")
			return nil
		}
		if done {
			if s.config.ExperimentalLoopbackOnly && !hostio.LoopbackRouteSDP(sdp) {
				s.abortProbe("备路路径无效")
				return nil
			}
			if e = s.routeProbe.stage.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: sdp}); e != nil {
				s.abortProbe("备路协商失败")
				return nil
			}
			s.routeProbe.phase = "probing"
			s.events.send(Event{Kind: "keyframe"})
		}
	case message.Kind == "probe-ready" && s.routeProbe.phase == "probing":
		if s.routeProbe.stage.pc.ConnectionState() != webrtc.PeerConnectionStateConnected || route(s.routeProbe.stage.pc) != "relay" {
			s.abortProbe("备路路径未验证")
			return nil
		}
		if s.routeProbe.commit {
			s.routeProbe.txn = hostio.NewHostRouteTransaction(s.routeProbe.id)
			s.routeProbe.txn.Begin()
			s.routeProbe.phase = "transaction"
			s.sendHostTransaction()
		} else {
			s.abortProbe("")
		}
	case message.Kind == "probe-cancel" && s.routeProbe.phase != "aborting":
		s.abortProbe("备路准备已取消")
	case message.Kind == "probe-abort-ack" && s.routeProbe.phase == "aborting":
		id, reason := s.routeProbe.id, s.routeProbe.errorText
		if s.routeProbe.releaseUnconfirmed {
			_ = routechannel.Send(s.controls.route, hostio.RouteMessage{Kind: "probe-blocked", Version: 1, ID: id, Error: "输入释放未确认，请断开会话"})
			return nil
		}
		if s.files != nil && !s.files.abort() {
			return nil
		}
		s.inputState.route.Store(id)
		s.inputState.generation.Add(1)
		s.routeProbe = nil
		s.inputState.clipboardPaused.Store(false)
		s.lastRouteOutcome = hostio.RouteMessage{Kind: "probe-done", Version: 1, ID: id, Error: reason}
		_ = routechannel.Send(s.controls.route, s.lastRouteOutcome)
	}
	return nil
}

func (s *hostSession) handleRouteStageResult(result hostStageResult) {
	if s.routeProbe == nil || result.id != s.routeProbe.id || s.routeProbe.phase != "building" {
		if result.stage != nil {
			_ = result.stage.pc.Close()
		}
		return
	}
	if result.err != nil {
		s.abortProbe("备路建立失败")
		return
	}
	s.routeProbe.stage = result.stage
	s.routeProbe.phase = "answer"
	if routechannel.SendSDP(s.controls.route, result.id, "offer", result.stage.offer) != nil {
		s.abortProbe("备路协商发送失败")
	}
}

func (s *hostSession) handleRouteTimeout() {
	s.abortProbe("备路准备超时")
}

func (s *hostSession) handleRouteTick() {
	if s.routeProbe != nil && s.routeProbe.phase == "probing" {
		s.events.send(Event{Kind: "keyframe"})
	}
	if s.routeProbe != nil && s.routeProbe.phase == "aborting" {
		_ = routechannel.Send(s.controls.route, hostio.RouteMessage{Kind: "probe-abort", Version: 1, ID: s.routeProbe.id, Error: s.routeProbe.errorText})
	}
	if s.routeProbe != nil && s.routeProbe.txn != nil {
		if p := s.routeProbe.txn.Phase(); p == "wait-displayed" || p == "wait-rollback-ready" {
			s.events.send(Event{Kind: "keyframe"})
		}
		s.sendHostTransaction()
	}
}
