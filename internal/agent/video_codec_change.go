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
	"errors"
	"slices"
	"strconv"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// Fence the previous decoder during native restart. Advanced color modes
// also wait for the native presenter before reporting the new mode.
type videoCodecChange struct {
	request   hostio.QualityMessage
	target    string
	previous  string
	received  bool
	trial     int
	ready     bool
	picture   bool
	ack       bool
	restoring bool
	failure   string
	encoder   string
	capture   string
}

func (s *hostSession) sendCodecStateWithCode(kind, id, reason, code string) {
	codec := s.videoCodec
	if change := s.codecChange; change != nil {
		codec = change.previous
	}
	s.sendQuality(hostio.QualityMessage{Kind: kind, ID: id, Error: reason, ErrorCode: code, Codec: codec,
		Preference: s.codecPreference, Codecs: s.codecOptions, Encoder: s.videoState.Encoder, Capture: s.videoState.Capture})
}

func (s *hostSession) sendCodecState(kind, id, reason string) {
	s.sendCodecStateWithCode(kind, id, reason, "")
}

func (s *hostSession) handleCodecRequest(request hostio.QualityMessage) {
	if request.Kind != "set-codec" {
		change := s.codecChange
		if change == nil || !change.ack || request.ID != change.request.ID || request.Codec != change.target {
			return
		}
		switch request.Kind {
		case "codec-received":
			if change.received {
				return
			}
			change.received = true
			s.videoCodec, s.video = change.target, s.videoTracks[change.target]
			s.refreshMultiScreen()
			s.videoStarted = false
			s.videoState.Encoder = change.encoder
			if change.capture != "" {
				s.videoState.Capture = change.capture
			}
			if hostio.IsAdvancedColor(change.target) {
				if hostio.IsColorCodec(change.target) {
					s.color.reset()
				}
				s.events.send(Event{Kind: "keyframe"})
				s.resetCodecTimer()
				return
			}
		case "codec-presented":
			if !change.received || !hostio.IsAdvancedColor(change.target) {
				return
			}
		}
		if change.restoring {
			s.finishCodecChange("codec-error", change.failure)
		} else {
			if !hostio.IsAdvancedColor(change.request.Preference) {
				s.codecPreference = change.request.Preference
			}
			s.finishCodecChange("codec-applied", "")
		}
		return
	}
	if !s.connected || !s.videoFormatReady || s.routeProbe != nil || s.pendingVideo != nil || s.displayPending != nil ||
		s.pending != nil && !s.pendingAutomatic || len(s.codecOptions) == 0 {
		s.sendCodecStateWithCode("codec-error", request.ID, "视频设置不可用或另一项切换正在进行", hostio.ErrQualityBusy)
		return
	}
	if request.Preference == hostio.CodecNormalColor {
		request.Preference = s.codecPreference
	}
	target := request.Preference
	if target == hostio.CodecAuto {
		target = hostio.CodecH264
		if s.codecAvailable(hostio.CodecH265) {
			target = hostio.CodecH265
		}
	}
	if !s.codecAvailable(target) || hostio.IsColorCodec(target) && (s.color == nil || s.color.channel.ReadyState() != webrtc.DataChannelStateOpen) {
		s.sendCodecState("codec-error", request.ID, "两端不支持此编码")
		return
	}
	if target == s.videoCodec {
		if !hostio.IsAdvancedColor(target) {
			s.codecPreference = request.Preference
		}
		s.syncMultiScreenCodec()
		s.syncWindowCodec()
		s.sendCodecState("codec-applied", request.ID, "")
		return
	}
	if hostio.IsAdvancedColor(target) {
		if s.multiScreen.layout.Epoch != 0 {
			s.stopMultiScreen("")
		}
		if s.windowRemote.hasActive() {
			s.stopAllWindows("codec-change")
		}
	}
	s.pendingVideo = &request
	s.codecChange = &videoCodecChange{request: request, target: target, previous: s.videoCodec}
	s.inputState.generation.Add(1)
	if s.windowRemote.mainPaused {
		s.events.send(Event{Kind: "video-resume"})
	}
	s.beginCodecTrial()
}

func (s *hostSession) codecAvailable(codec string) bool {
	return slices.ContainsFunc(s.codecOptions, func(item hostio.VideoCodecOption) bool { return item.Codec == codec })
}

func (s *hostSession) resetCodecTimer() {
	if s.videoTimer != nil {
		s.videoTimer.Stop()
	}
	s.videoTimer = time.NewTimer(7 * time.Second)
	s.videoTimeout = s.videoTimer.C
}

func (change *videoCodecChange) nativeID() string {
	return change.request.ID + "-" + strconv.Itoa(change.trial)
}

func (s *hostSession) beginCodecTrial() {
	change := s.codecChange
	change.trial++
	change.ready, change.picture, change.ack, change.received = false, false, false, false
	s.resetCodecTimer()
	event := Event{Kind: "video-codec-prepare", ID: change.nativeID(), Codec: change.target}
	if !hostio.IsColorCodec(change.target) && (hostio.IsColorCodec(s.videoCodec) || hostio.IsColorCodec(change.previous)) {
		event.Bitrate = s.rateBaseline
	}
	s.events.send(event)
}

func (s *hostSession) handleCodecCommand(data []byte) (bool, error) {
	var reply hostio.QualityMessage
	if json.Unmarshal(data, &reply) != nil {
		return false, nil
	}
	change := s.codecChange
	if reply.Kind == "color-lost" {
		if s.videoCodec == reply.Codec && hostio.IsAdvancedColor(reply.Codec) {
			if change != nil {
				if change.target == reply.Codec {
					return true, s.failCodecChange(reply.Error)
				}
				return true, nil
			}
			s.restoreRegularColor(reply.Error)
		}
		return true, nil
	}
	if change == nil || (reply.Kind != "codec-prepared" && reply.Kind != "codec-prepare-failed") {
		return false, nil
	}
	if reply.ID != change.nativeID() || reply.Codec != change.target {
		return true, nil
	}
	if reply.Kind == "codec-prepare-failed" {
		return true, s.failCodecChange(reply.Error)
	}
	change.ready, change.encoder, change.capture = true, reply.Encoder, reply.Capture
	s.announceCodecTrack()
	return true, nil
}

func (s *hostSession) observeCodecFrame(frame hostio.Frame) {
	change := s.codecChange
	if !change.ack && !change.picture && matchingVideoKeyframe(change.target, frame) {
		change.picture = true
		s.announceCodecTrack()
	}
}

func (s *hostSession) announceCodecTrack() {
	change := s.codecChange
	if change.ack || !change.ready || !change.picture {
		return
	}
	change.ack = true
	s.resetCodecTimer()
	s.sendQuality(hostio.QualityMessage{Kind: "codec-track", ID: change.request.ID, Codec: change.target})
}

func (s *hostSession) failCodecChange(reason string) error {
	change := s.codecChange
	if reason == "" {
		reason = "无法启动视频编码器"
	}
	if change.restoring && hostio.IsAdvancedColor(change.target) {
		change.target, change.failure = s.regularColorTarget(), reason
		s.beginCodecTrial()
		return nil
	}
	if change.restoring && change.target != hostio.CodecH264 && !change.ack && s.codecAvailable(hostio.CodecH264) {
		change.target, change.failure = hostio.CodecH264, reason
		s.beginCodecTrial()
		return nil
	}
	if change.restoring || change.ack && !hostio.IsAdvancedColor(change.target) {
		s.sendVideoFatal(change.request.ID, reason)
		return errors.New(reason)
	}
	if change.request.Preference == hostio.CodecAuto && change.target == hostio.CodecH265 && s.codecAvailable(hostio.CodecH264) {
		change.target = hostio.CodecH264
	} else {
		change.target, change.restoring, change.failure = change.previous, true, reason
		if hostio.IsColorCodec(change.previous) && s.color.channel.ReadyState() != webrtc.DataChannelStateOpen {
			change.target = s.regularColorTarget()
		}
	}
	s.beginCodecTrial()
	return nil
}

func (s *hostSession) regularColorTarget() string {
	target := s.codecPreference
	if target == hostio.CodecAuto || !s.codecAvailable(target) {
		target = hostio.CodecH264
		if s.codecAvailable(hostio.CodecH265) {
			target = hostio.CodecH265
		}
	}
	return target
}

func (s *hostSession) restoreRegularColor(reason string) {
	if s.codecChange != nil || !hostio.IsAdvancedColor(s.videoCodec) {
		return
	}
	request := hostio.QualityMessage{ID: "color-fallback", Preference: s.codecPreference}
	target := s.regularColorTarget()
	s.pendingVideo = &request
	s.codecChange = &videoCodecChange{request: request, target: target, previous: hostio.CodecH264,
		restoring: true, failure: reason}
	s.inputState.generation.Add(1)
	s.beginCodecTrial()
}

func (s *hostSession) finishCodecChange(kind, reason string) {
	id := s.codecChange.request.ID
	s.videoTimer.Stop()
	s.videoTimer, s.videoTimeout = nil, nil
	s.codecChange, s.pendingVideo = nil, nil
	s.inputState.generation.Add(1)
	s.videoStarted, s.rateConfirmed = false, false
	s.clearRejection()
	if !hostio.IsColorCodec(s.videoCodec) && s.color != nil {
		s.color.reset()
	}
	s.sendCodecState(kind, id, reason)
	s.events.send(Event{Kind: "video-codec-active"})
	if s.windowRemote.mainPaused {
		s.events.send(Event{Kind: "video-pause"})
	} else {
		s.events.send(Event{Kind: "keyframe"})
	}
	if kind == "codec-applied" {
		s.syncMultiScreenCodec()
		s.syncWindowCodec()
	}
}
