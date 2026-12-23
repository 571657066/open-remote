// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"context"
	"errors"
	"time"

	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

const RecoveryWindow = 60 * time.Second

// Pion checks every 200 ms. The default seven requests can exhaust a
// candidate pair well before the next restart at our four-second cap.
// Cover the full backoff plus one second of scheduling and signaling jitter.
func ConfigureRestartChecks(se *webrtc.SettingEngine, enabled bool) {
	if enabled {
		se.SetICEMaxBindingRequests(25)
	}
}

var ErrRecovery = errors.New("网络中断，60 秒内未能恢复连接")
var ErrSignaling = errors.New("信令连接中断，请重新连接")

// Recovery belongs to one session loop. No second goroutine may mutate
// the SDP or the timer state. A new hint never extends the grace period.
type Recovery struct {
	Initial        InitialICE
	Mobile         bool
	Enabled        bool
	Network        <-chan struct{}
	Timeout, Retry <-chan time.Time
	send           func(sigproto.Message) error
	generation     uint64
	pending        bool
	attempts       int
}

// NetworkChanges also lets legacy viewers fall back to a normal authenticated join.
func NetworkChanges(ctx context.Context) <-chan struct{} { return networkChanges(ctx) }

func (r *Recovery) Init(ctx context.Context, enabled bool, send func(sigproto.Message) error) {
	r.Enabled, r.send = enabled, send
	if enabled {
		r.Network = networkChanges(ctx)
	}
}

func (r *Recovery) Begin() bool {
	if r.Timeout != nil {
		return false
	}
	r.Initial.Retire()
	r.Timeout = time.After(RecoveryWindow)
	return true
}

func (r *Recovery) Connected() {
	r.Timeout, r.Retry = nil, nil
	r.attempts = 0
}

func (r *Recovery) Request() error {
	if r.Enabled && r.Begin() {
		if r.send(sigproto.Message{Kind: "restart-request", Generation: r.generation}) != nil {
			return ErrSignaling
		}
	}
	return nil
}

func retryDelay(attempt int) time.Duration {
	return 500 * time.Millisecond << min(attempt, 3)
}

// Offer is called immediately on the first trigger and subsequently by
// the retry timer. Wait for an answer before changing local credentials again.
func (r *Recovery) Offer(ctx context.Context, pc *webrtc.PeerConnection) error {
	return r.OfferVia(ctx, pc, r.send)
}

func (r *Recovery) Pending() bool { return r.pending }

// OfferVia pipelines a moving controller's first offer with socket replacement.
func (r *Recovery) OfferVia(ctx context.Context, pc *webrtc.PeerConnection, send func(sigproto.Message) error) error {
	r.Retry = nil
	if !r.Enabled || r.pending {
		return nil
	}
	gather := r.gatherer(pc)
	offer, err := pc.CreateOffer(&webrtc.OfferOptions{ICERestart: true})
	if err != nil {
		return errors.New("无法重新收集网络路径")
	}
	if err = gather(ctx, offer); err != nil {
		return err
	}
	r.generation++
	r.pending = true
	if send(sigproto.Message{Kind: "restart-offer", Generation: r.generation, SDP: pc.LocalDescription().SDP}) != nil {
		return ErrSignaling
	}
	return nil
}

func (r *Recovery) ApplyAnswer(pc *webrtc.PeerConnection, m sigproto.Message) error {
	if !r.Enabled || !r.pending || m.Generation != r.generation {
		return errors.New("重连应答序号错误")
	}
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: m.SDP}); err != nil {
		return err
	}
	r.pending = false
	if r.Timeout != nil {
		delay := retryDelay(r.attempts)
		if r.Mobile {
			// Replacing credentials on each short desktop retry invalidates
			// in-flight relay checks. Give this generation a full check interval.
			delay = max(delay, 4*time.Second)
		}
		r.Retry = time.After(delay)
		r.attempts++
	}
	return nil
}

func (r *Recovery) Answer(ctx context.Context, pc *webrtc.PeerConnection, m sigproto.Message) error {
	if !r.Enabled || m.Kind != "restart-offer" || m.Generation != r.generation+1 {
		return errors.New("重连请求序号错误")
	}
	r.Begin()
	gather := r.gatherer(pc)
	if err := pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: m.SDP}); err != nil {
		return err
	}
	answer, err := pc.CreateAnswer(nil)
	if err != nil {
		return err
	}
	if err = gather(ctx, answer); err != nil {
		return err
	}
	r.generation = m.Generation
	if r.send(sigproto.Message{Kind: "restart-answer", Generation: r.generation, SDP: pc.LocalDescription().SDP}) != nil {
		return ErrSignaling
	}
	return nil
}
