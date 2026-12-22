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

package gcc

import (
	"encoding/binary"
	"errors"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"github.com/pepedd864/open-remote/internal/agent/gcc/internal/cc"
	"github.com/pepedd864/open-remote/internal/agent/gcc/internal/ntp"
	"github.com/pion/interceptor"
	upstream "github.com/pion/interceptor/pkg/gcc"
	"github.com/pion/rtcp"
	"github.com/pion/rtp"
)

const (
	transportCCURI = "http://www.ietf.org/id/draft-holmer-rmcat-transport-wide-cc-extensions-01"
	latestBitrate  = 10_000
	minBitrate     = 5_000
	maxBitrate     = 50_000_000
)

// ErrSendSideBWEClosed is raised when SendSideBWE.WriteRTCP is called after SendSideBWE.Close.
var ErrSendSideBWEClosed = errors.New("SendSideBwe closed")

type Pacer = upstream.Pacer

// ProbeAttribute marks a packet that the pacer sends faster than the target, so
// that its rate on the path is measured apart.
type ProbeAttribute = cc.ProbeKey

// SendSideBWE drives pathCapacity from TWCC/CCFeedback reports and paces media.
type SendSideBWE struct {
	pathLimit         func() int
	capacity          pathCapacity
	pathSince         time.Time
	pacer             Pacer
	feedbackAdapter   *cc.FeedbackAdapter
	stampTWCC         bool
	transportSequence atomic.Uint32
	repairSequences   sync.Map // map[uint32]*atomic.Uint32, by RTX SSRC

	onTargetBitrateChange func(bitrate int)
	onRTTUpdate           func(rtt time.Duration)

	lock          sync.Mutex
	latestBitrate int
	minBitrate    int
	maxBitrate    int

	close     chan struct{}
	closeLock sync.RWMutex
}

// Option configures a bandwidth estimator.
type Option func(*SendSideBWE) error

func SendSideBWEInitialBitrate(rate int) Option {
	return func(e *SendSideBWE) error { e.latestBitrate = rate; return nil }
}

func SendSideBWEMaxBitrate(rate int) Option {
	return func(e *SendSideBWE) error { e.maxBitrate = rate; return nil }
}

func SendSideBWEMinBitrate(rate int) Option {
	return func(e *SendSideBWE) error { e.minBitrate = rate; return nil }
}

func SendSideBWEPacer(p Pacer) Option {
	return func(e *SendSideBWE) error { e.pacer = p; return nil }
}

// SendSideBWEStampTWCC numbers packets at departure when a pacer may
// reorder or discard them before writing to the transport.
func SendSideBWEStampTWCC() Option {
	return func(e *SendSideBWE) error { e.stampTWCC = true; return nil }
}

// SendSideBWEOnRTT registers a callback invoked with each valid TWCC RTT sample.
func SendSideBWEOnRTT(f func(time.Duration)) Option {
	return func(e *SendSideBWE) error { e.onRTTUpdate = f; return nil }
}

// NewSendSideBWE creates a new sender side bandwidth estimator.
func NewSendSideBWE(opts ...Option) (*SendSideBWE, error) {
	send := &SendSideBWE{
		latestBitrate: latestBitrate,
		minBitrate:    minBitrate,
		maxBitrate:    maxBitrate,
		close:         make(chan struct{}),
	}
	for _, opt := range opts {
		if err := opt(send); err != nil {
			return nil, err
		}
	}
	if send.pacer == nil {
		send.pacer = upstream.NewLeakyBucketPacer(send.latestBitrate)
	}
	// Keep up to roughly one second of feedback at the configured rate (about
	// 1,200 bytes per RTP packet). Keep the history below one TWCC sequence cycle.
	send.feedbackAdapter = cc.NewFeedbackAdapter(min(48_000, max(250, send.maxBitrate/9600)))
	return send, nil
}

// AddStream adds a new stream to the bandwidth estimator.
func (e *SendSideBWE) AddStream(info *interceptor.StreamInfo, writer interceptor.RTPWriter) interceptor.RTPWriter {
	var hdrExtID uint8
	for _, ext := range info.RTPHeaderExtensions {
		if ext.URI == transportCCURI {
			hdrExtID = uint8(ext.ID) //nolint:gosec // G115
			break
		}
	}
	if info.SSRCRetransmission != 0 {
		e.repairSequences.Store(info.SSRCRetransmission, new(atomic.Uint32))
	}
	e.pacer.AddStream(info.SSRC, interceptor.RTPWriterFunc(
		func(header *rtp.Header, payload []byte, attributes interceptor.Attributes) (int, error) {
			// Pion reserves one RTX sequence number per stored packet, so a
			// second repair of that packet repeats it. Give each RTX its own
			// sequence number so the receiver's SRTP replay check accepts it.
			if next, ok := e.repairSequences.Load(header.SSRC); ok {
				header.SequenceNumber = uint16(next.(*atomic.Uint32).Add(1)) //nolint:gosec,forcetypeassert // wraps
			}
			if hdrExtID != 0 {
				if e.stampTWCC {
					extension := binary.BigEndian.AppendUint16(nil, uint16(e.transportSequence.Add(1)-1))
					if err := header.SetExtension(hdrExtID, extension); err != nil {
						return 0, err
					}
				}
				if attributes == nil {
					attributes = make(interceptor.Attributes)
				}
				attributes.Set(cc.TwccExtensionAttributesKey, hdrExtID)
			}
			if err := e.feedbackAdapter.OnSent(time.Now(), header, len(payload)+int(header.PaddingSize), attributes); err != nil {
				return 0, err
			}
			return writer.Write(header, payload, attributes)
		},
	))
	return e.pacer
}

// WriteRTCP feeds RTCP transport feedback into the path capacity estimator.
func (e *SendSideBWE) WriteRTCP(pkts []rtcp.Packet, _ interceptor.Attributes) error {
	now := time.Now()
	e.closeLock.RLock()
	defer e.closeLock.RUnlock()
	if e.isClosed() {
		return ErrSendSideBWEClosed
	}
	for _, pkt := range pkts {
		var acks []cc.Acknowledgment
		var err error
		var feedbackSentTime time.Time
		switch fb := pkt.(type) {
		case *rtcp.TransportLayerCC:
			acks, err = e.feedbackAdapter.OnTransportCCFeedback(now, fb)
			if err != nil {
				return err
			}
			for i, ack := range acks {
				if i == 0 || ack.Arrival.After(feedbackSentTime) {
					feedbackSentTime = ack.Arrival
				}
			}
		case *rtcp.CCFeedbackReport:
			acks = e.feedbackAdapter.OnRFC8888Feedback(now, fb)
			feedbackSentTime = ntp.ToTime(uint64(fb.ReportTimestamp) << 16)
		default:
			continue
		}
		feedbackMinRTT := time.Duration(math.MaxInt)
		for _, ack := range acks {
			if ack.Arrival.IsZero() {
				continue
			}
			pendingTime := feedbackSentTime.Sub(ack.Arrival)
			rtt := now.Sub(ack.Departure) - pendingTime
			feedbackMinRTT = time.Duration(min(int(rtt), int(feedbackMinRTT)))
		}
		e.updateCapacity(now, feedbackMinRTT, acks)
		if feedbackMinRTT < math.MaxInt && e.onRTTUpdate != nil && feedbackMinRTT > 0 && feedbackMinRTT < 10*time.Second {
			e.onRTTUpdate(feedbackMinRTT)
		}
	}
	return nil
}

// GetTargetBitrate returns the current target bitrate in bits per second.
func (e *SendSideBWE) GetTargetBitrate() int {
	e.lock.Lock()
	defer e.lock.Unlock()
	return e.latestBitrate
}

// GetStats returns estimator statistics for Pion's BandwidthEstimator interface.
func (e *SendSideBWE) GetStats() map[string]any {
	e.lock.Lock()
	defer e.lock.Unlock()
	usage := "normal"
	if e.capacity.stats.pressure {
		usage = "overuse"
	}
	return map[string]any{
		"targetBitrate":   e.latestBitrate,
		"lossBasisPoints": e.capacity.lossBP,
		"forwardMs":       float64(e.capacity.stats.forward.Microseconds()) / 1000.0,
		"usage":           usage,
	}
}

// OnTargetBitrateChange registers a callback invoked when the target bitrate changes.
func (e *SendSideBWE) OnTargetBitrateChange(f func(bitrate int)) {
	e.onTargetBitrateChange = f
}

func (e *SendSideBWE) isClosed() bool {
	select {
	case <-e.close:
		return true
	default:
		return false
	}
}

// Close stops and closes the bandwidth estimator.
func (e *SendSideBWE) Close() error {
	e.closeLock.Lock()
	defer e.closeLock.Unlock()
	close(e.close)
	return e.pacer.Close()
}
