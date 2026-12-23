// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"context"
	"fmt"
	"sync/atomic"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

type peerState struct {
	peer  *webrtc.PeerConnection
	state webrtc.PeerConnectionState
}

func watchPeer(ctx context.Context, pc *webrtc.PeerConnection, states chan<- peerState) {
	pc.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
		select {
		case states <- peerState{pc, state}:
		case <-ctx.Done():
		}
	})
}

type hostRouteStage struct {
	id           string
	pc           *webrtc.PeerConnection
	video, audio *webrtc.TrackLocalStaticSample
	controls     *hostControls
	reports      chan int
	offer        string
	lastProbe    time.Time
}
type hostStageResult struct {
	id    string
	stage *hostRouteStage
	err   error
}

// hostRouteProbe owns one test-only preparation or switch transaction.
type hostRouteProbe struct {
	id                 string
	phase              string
	stage              *hostRouteStage
	answer             hostio.RouteAssembler
	cancel             context.CancelFunc
	timer              *time.Timer
	errorText          string
	releaseUnconfirmed bool
	commit             bool
	txn                *hostio.HostRouteTransaction
	oldVideo, oldAudio *webrtc.TrackLocalStaticSample
	activated          bool
}

// probe sends at most one IDR per second within the caller's per-second
// payload budget. It must be called from the session loop; the active peer
// continues to receive every frame. A zero budget disables probing.
func (s *hostRouteStage) probe(frame []byte, now time.Time, budgetBytes int) (bool, error) {
	if s == nil || s.pc == nil || s.video == nil || now.IsZero() || budgetBytes <= 0 || len(frame) > budgetBytes || s.pc.ConnectionState() != webrtc.PeerConnectionStateConnected || route(s.pc) != "relay" || !hostio.ContainsIDR(frame) || !s.lastProbe.IsZero() && now.Sub(s.lastProbe) < time.Second {
		return false, nil
	}
	if _, err := writeSenderSample(s.pc, s.video, 0, media.Sample{Data: frame, Duration: time.Second}, true); err != nil {
		return false, err
	}
	s.lastProbe = now
	return true, nil
}

func buildHostStage(ctx context.Context, id string, config Config, codec string, approved sigproto.Message, profile sigproto.Profile, events *eventWriter, input *inputGate, active *atomic.Pointer[webrtc.PeerConnection], files *sessionFiles, notices *controlEvents, states chan<- peerState) (stage *hostRouteStage, err error) {
	backup := approved
	backup.RelayOnly = true
	if approved.RelayVideoBitrate >= 400_000 {
		profile.MaxBitrate = min(profile.MaxBitrate, approved.RelayVideoBitrate)
		profile.InitialBitrate = min(profile.InitialBitrate, profile.MaxBitrate, 900_000)
	}
	reports := make(chan int, 1)
	pc, err := newSender(config.IncludeLoopback, config.ExperimentalLoopbackOnly, backup, profile, reports)
	if err != nil {
		return nil, err
	}
	defer func() {
		if err != nil {
			peerLosses.Delete(pc)
			pc.Close()
		}
	}()
	// This peer is relay-only. Bound even its pre-commit keyframe.
	if entry, ok := senderPacers.Load(pc); ok {
		entry.(*measuredPacer).setRelayBudget(profile.MaxBitrate)
	}
	watchPeer(ctx, pc, states)
	video, sender, err := addTrack(pc, videoCapability(codec), "desktop")
	if err != nil {
		return nil, err
	}
	go readVideoFeedback(ctx, sender, events, pc, active)
	var audio *webrtc.TrackLocalStaticSample
	if approved.Audio {
		var s *webrtc.RTPSender
		audio, s, err = addTrack(pc, webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "sound")
		if err != nil {
			return nil, err
		}
		go func() {
			for {
				if _, _, e := s.ReadRTCP(); e != nil {
					return
				}
			}
		}()
	}
	controls, err := createHostControls(pc, approved, events, input, active, files, notices, true)
	if err != nil {
		return nil, err
	}
	if controls.route == nil {
		return nil, fmt.Errorf("TURN unavailable")
	}
	offer, err := pc.CreateOffer(nil)
	if err != nil {
		return nil, err
	}
	if err = Gather(ctx, pc, offer); err != nil {
		return nil, err
	}
	return &hostRouteStage{id: id, pc: pc, video: video, audio: audio, controls: controls, reports: reports, offer: pc.LocalDescription().SDP}, nil
}
