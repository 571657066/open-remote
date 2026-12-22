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

package hostio

import (
	"bytes"
	"context"
	"encoding/json"
	"image/png"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/pion/webrtc/v4"
)

const (
	ClipboardChannel  = "clipboard-v2"
	ClipboardImageMax = 8 << 20
	ClipboardIPCMax   = (ClipboardImageMax+2)/3*4 + 1024
	clipboardChunk    = 16 << 10
	clipboardTextMax  = 128 << 10
	clipboardDeadline = 60 * time.Second
)

// Data is base64 only between the local helper and the native client. On the
// peer connection a JSON header is followed by ordered binary messages.
type RichClipboard struct {
	Action   string `json:"action"`
	ID       string `json:"id"`
	Revision string `json:"revision,omitempty"`
	Format   string `json:"format,omitempty"`
	Data     []byte `json:"data,omitempty"`
}

type clipboardHeader struct {
	RichClipboard
	Size int `json:"size,omitempty"`
}

func (m RichClipboard) validHeader(size int, reply bool) bool {
	if len(m.ID) == 0 || len(m.ID) > 64 || len(m.Revision) > 32 ||
		!validClipboardToken(m.ID) || !validClipboardToken(m.Revision) || size < 0 {
		return false
	}
	switch m.Action {
	case "read":
		if reply {
			return false
		}
	case "write":
		if reply || m.Revision != "" {
			return false
		}
		return validClipboardSize(m.Format, size)
	case "data":
		return reply && m.Revision != "" && validClipboardSize(m.Format, size)
	case "written", "unchanged", "unavailable":
		if !reply {
			return false
		}
	default:
		return false
	}
	return size == 0 && m.Format == ""
}

func validClipboardToken(s string) bool {
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' ||
			c >= 'A' && c <= 'Z' || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

func validClipboardSize(format string, count int) bool {
	return count > 0 && (format == "text/plain" && count <= clipboardTextMax ||
		format == "image/png" && count <= ClipboardImageMax)
}

func (m RichClipboard) validData() bool {
	switch m.Format {
	case "text/plain":
		return utf8.Valid(m.Data) && bytes.IndexByte(m.Data, 0) < 0
	case "image/png":
		config, err := png.DecodeConfig(bytes.NewReader(m.Data))
		return err == nil && config.Width > 0 && config.Height > 0 &&
			int64(config.Width)*int64(config.Height) <= 40_000_000
	default:
		return len(m.Data) == 0
	}
}

func ParseRichClipboard(raw []byte, reply bool) (RichClipboard, bool) {
	var message RichClipboard
	if len(raw) > ClipboardIPCMax || json.Unmarshal(raw, &message) != nil {
		return message, false
	}
	return message, message.validHeader(len(message.Data), reply) && message.validData()
}

// ClipboardReceiver holds one incomplete transfer on an ordered DataChannel.
// No native operation runs until the complete, validated item is available.
type ClipboardReceiver struct {
	header  clipboardHeader
	expires time.Time
}

func (r *ClipboardReceiver) Receive(msg webrtc.DataChannelMessage, reply bool) (RichClipboard, bool) {
	if msg.IsString {
		*r = ClipboardReceiver{}
		var h clipboardHeader
		if len(msg.Data) > 512 || json.Unmarshal(msg.Data, &h) != nil ||
			len(h.Data) != 0 || !h.validHeader(h.Size, reply) {
			return RichClipboard{}, false
		}
		if h.Size == 0 {
			return h.RichClipboard, true
		}
		r.header = h
		r.expires = time.Now().Add(clipboardDeadline)
		return RichClipboard{}, false
	}
	h := &r.header
	remaining := h.Size - len(h.Data)
	if remaining == 0 || len(msg.Data) != min(clipboardChunk, remaining) || time.Now().After(r.expires) {
		*r = ClipboardReceiver{}
		return RichClipboard{}, false
	}
	h.Data = append(h.Data, msg.Data...)
	if len(h.Data) < h.Size {
		return RichClipboard{}, false
	}
	m := h.RichClipboard
	*r = ClipboardReceiver{}
	return m, m.validData()
}

// ClipboardSender keeps large writes off the session and media loops. A small
// send queue avoids monopolizing the same transport used by keyboard and video.
type ClipboardSender struct {
	Channel *webrtc.DataChannel
	busy    atomic.Bool
}

func (s *ClipboardSender) Submit(ctx context.Context, m RichClipboard, failed func()) bool {
	if s == nil || s.Channel.ReadyState() != webrtc.DataChannelStateOpen || !s.busy.CompareAndSwap(false, true) {
		return false
	}
	go func() {
		ctx, cancel := context.WithTimeout(ctx, clipboardDeadline)
		defer cancel()
		ok := s.send(ctx, m)
		s.busy.Store(false)
		if !ok && failed != nil {
			failed()
		}
	}()
	return true
}

func (s *ClipboardSender) send(ctx context.Context, m RichClipboard) bool {
	data := m.Data
	m.Data = nil
	header, err := json.Marshal(clipboardHeader{RichClipboard: m, Size: len(data)})
	if ctx.Err() != nil || err != nil || s.Channel.SendText(string(header)) != nil {
		return false
	}
	for len(data) > 0 {
		for s.Channel.BufferedAmount() > 48<<10 {
			if s.Channel.ReadyState() != webrtc.DataChannelStateOpen {
				return false
			}
			select {
			case <-ctx.Done():
				return false
			case <-time.After(5 * time.Millisecond):
			}
		}
		n := min(len(data), clipboardChunk)
		if ctx.Err() != nil || s.Channel.Send(data[:n]) != nil {
			return false
		}
		data = data[n:]
	}
	return true
}
