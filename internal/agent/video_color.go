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
	"encoding/binary"
	"slices"
	"sync/atomic"
	"time"

	"github.com/pepedd864/open-remote/internal/hostio"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

type colorSender struct {
	channel  *webrtc.DataChannel
	received atomic.Uint32
	serial   uint32
	base     []byte
	latest   []byte
	queued   []byte
	offset   int
	next     time.Time
	sentAt   time.Time
}

func (s *hostSession) addColorChannel() error {
	if s.approved.Mode == sigproto.ModeDisplay || s.videoTracks == nil || !slices.ContainsFunc(s.config.Codecs, hostio.IsColorCodec) {
		return nil
	}
	channel, err := s.pc.CreateDataChannel(hostio.ColorChannel, nil)
	if err != nil {
		return err
	}
	s.color = &colorSender{channel: channel}
	s.colorClosed = make(chan struct{}, 1)
	channel.OnClose(func() {
		select {
		case s.colorClosed <- struct{}{}:
		default:
		}
	})
	channel.OnMessage(func(message webrtc.DataChannelMessage) {
		if !message.IsString && len(message.Data) == 4 {
			s.color.received.Store(binary.BigEndian.Uint32(message.Data))
		}
	})
	return nil
}

func (c *colorSender) reset() {
	c.base, c.latest = nil, nil
	c.next, c.sentAt = time.Time{}, time.Time{}
}

func (c *colorSender) begin(now time.Time, bitrate int, display string) (size int, fits bool) {
	if c.latest == nil || now.Before(c.next) || c.base != nil && c.received.Load() != c.serial {
		return 0, true
	}
	serial := c.serial + 1
	if serial == 0 {
		serial++
	}
	frame := c.latest
	c.latest = nil
	base := c.base
	if display != "" {
		base = nil // The first frame of a display change has no old reference.
	}
	wire, err := hostio.EncodeColor(frame, base, serial)
	if err != nil || len(wire) > hostio.ColorWireMax {
		return 0, false
	}
	if len(wire) == 0 {
		return 0, true
	}
	envelope := make([]byte, 8, 8+len(display))
	binary.BigEndian.PutUint32(envelope, serial)
	binary.BigEndian.PutUint32(envelope[4:], uint32(len(wire)))
	if c.channel.Send(append(envelope, display...)) != nil {
		_ = c.channel.Close()
		return 0, true
	}
	copy(frame[:hostio.ColorHeader], wire[:hostio.ColorHeader])
	c.base, c.serial = frame, serial
	c.queued, c.offset = wire, 0
	c.sentAt = now
	// Charge the actual compressed bytes to the session bitrate.
	c.next = now.Add(time.Duration(len(wire)*8) * time.Second / time.Duration(max(hostio.MinVideoBitrate, bitrate)))
	return len(wire), true
}

func (c *colorSender) pump() {
	// Leave room in SCTP for input and the other session data channels.
	for c.queued != nil && c.channel.BufferedAmount() < 64<<10 {
		end := min(c.offset+hostio.ColorChunk, len(c.queued))
		if c.channel.Send(c.queued[c.offset:end]) != nil {
			_ = c.channel.Close()
			return
		}
		c.offset = end
		if end == len(c.queued) {
			c.queued = nil
		}
	}
}

// The Go sender paces compressed color frames. There's no native encoder
// to confirm the rate, and a new budget also applies to a waiting frame.
func (s *hostSession) setColorBitrate(target int, now time.Time) {
	if c := s.color; c != nil && target != s.rateBaseline && c.next.After(now) {
		remaining := float64(c.next.Sub(now))
		c.next = now.Add(time.Duration(remaining * float64(max(hostio.MinVideoBitrate, s.rateBaseline)) /
			float64(max(hostio.MinVideoBitrate, target))))
		if c.latest != nil && c.queued == nil {
			s.colorWake = time.After(0)
		}
	}
	s.rateBaseline, s.rateConfirmed = target, true
}

func (s *hostSession) tickColor() error {
	s.colorWake = nil
	c := s.color
	if c == nil {
		return nil
	}
	if c.channel.ReadyState() != webrtc.DataChannelStateOpen {
		c.reset()
		c.queued = nil
		count := len(s.codecOptions)
		s.codecOptions = slices.DeleteFunc(s.codecOptions, func(option hostio.VideoCodecOption) bool {
			return hostio.IsColorCodec(option.Codec)
		})
		if len(s.codecOptions) != count {
			s.announce()
		}
		s.restoreRegularColor("色彩传输通道已关闭")
		return nil
	}
	now := time.Now()
	if c.base != nil && c.received.Load() != c.serial && now.Sub(c.sentAt) > 10*time.Second {
		_ = c.channel.Close()
		s.restoreRegularColor("色彩画面接收超时")
		return nil
	}
	if c.queued == nil && hostio.IsColorCodec(s.videoCodec) {
		var display string
		if s.displayPending != nil && s.displayApplied && !s.displayMarked {
			display = s.displayPending.ID
		}
		sent, fits := c.begin(now, s.rateBaseline, display)
		if !fits {
			const reason = "当前画面超出全色度传输上限"
			if s.codecChange != nil {
				return s.failCodecChange(reason)
			}
			s.restoreRegularColor(reason)
			return nil
		}
		if sent > 0 {
			if display != "" {
				s.displayMarked = true
			}
			s.sentBytes += int64(sent)
			s.videoSent = true
		}
	}
	c.pump()
	switch {
	case c.queued != nil:
		s.colorWake = time.After(5 * time.Millisecond)
	case c.base != nil && c.received.Load() != c.serial:
		s.colorWake = time.After(20 * time.Millisecond)
	case c.latest != nil:
		s.colorWake = time.After(max(0, time.Until(c.next)))
	}
	return nil
}

func (s *hostSession) handleColorFrame(frame hostio.Frame) error {
	format, _, ok := hostio.ParseColorPixels(frame.Data)
	if !ok || s.color == nil {
		return nil
	}
	if change := s.codecChange; change != nil && !change.received {
		s.observeCodecFrame(frame)
		return nil
	}
	if s.videoCodec != format.Codec {
		return nil
	}
	if s.displayPending != nil && !s.displayApplied {
		return nil
	}
	s.color.latest = frame.Data
	if s.colorWake == nil {
		return s.tickColor()
	}
	return nil
}
