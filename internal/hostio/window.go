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
	"encoding/binary"
	"strconv"
	"strings"
)

const (
	WindowChannel      = "window-v1"
	WindowSlots        = 8
	MaxVideoSlots      = MultiScreenSlots + WindowSlots
	WindowHeader       = 5
	WindowControlMax   = 64 << 10
	WindowMessageLimit = 20 << 10
	windowAttributeV1  = "a=x-openremote-window:1"
	windowAttributeV2  = "a=x-openremote-window:2"
)

func WindowTrack(slot uint8) string { return "window-" + strconv.Itoa(int(slot)) }

func WindowSlot(track string) uint8 {
	for slot := uint8(1); slot <= WindowSlots; slot++ {
		if track == WindowTrack(slot) {
			return slot
		}
	}
	return 0
}

// WindowInfo describes one shareable top-level window on the host.
type WindowInfo struct {
	WindowID  uint64  `json:"windowId"`
	PID       int     `json:"pid,omitempty"`
	AppName   string  `json:"appName"`
	Title     string  `json:"title"`
	Width     int     `json:"width"`
	Height    int     `json:"height"`
	Scale     float64 `json:"scale,omitempty"`
	Minimized bool    `json:"minimized,omitempty"`
	IconKey   string  `json:"iconKey,omitempty"`
}

func (w WindowInfo) Valid() bool {
	return w.WindowID != 0 &&
		len(w.AppName) > 0 && len(w.AppName) <= 160 &&
		len(w.Title) <= 256 &&
		w.Width >= 0 && w.Width <= 16384 &&
		w.Height >= 0 && w.Height <= 16384 &&
		len(w.IconKey) <= 64
}

// WindowStream describes one actively streamed remote window.
type WindowStream struct {
	Slot         uint8   `json:"slot"`
	Epoch        uint32  `json:"epoch"`
	WindowID     uint64  `json:"windowId"`
	PID          int     `json:"pid,omitempty"`
	AppName      string  `json:"appName"`
	Title        string  `json:"title"`
	Width        int     `json:"width"`
	Height       int     `json:"height"`
	CanvasWidth  int     `json:"canvasWidth,omitempty"`
	CanvasHeight int     `json:"canvasHeight,omitempty"`
	ContentX     int     `json:"contentX,omitempty"`
	ContentY     int     `json:"contentY,omitempty"`
	Scale        float64 `json:"scale,omitempty"`
	Minimized    bool    `json:"minimized,omitempty"`
	State        string  `json:"state,omitempty"`
	Codec        string  `json:"codec,omitempty"`
	Encoder      string  `json:"encoder,omitempty"`
	Capture      string  `json:"capture,omitempty"`
}

func (s WindowStream) Valid() bool {
	if s.Slot < 1 || s.Slot > WindowSlots || s.Epoch == 0 || s.WindowID == 0 ||
		len(s.AppName) == 0 || len(s.AppName) > 160 || len(s.Title) > 256 ||
		s.Width < 0 || s.Width > 16384 || s.Height < 0 || s.Height > 16384 ||
		s.CanvasWidth < 0 || s.CanvasWidth > 16384 || s.CanvasHeight < 0 || s.CanvasHeight > 16384 ||
		s.ContentX < 0 || s.ContentX > 8192 || s.ContentY < 0 || s.ContentY > 8192 ||
		len(s.Codec) > 32 || len(s.Encoder) > 128 || len(s.Capture) > 128 {
		return false
	}
	switch s.State {
	case "", "starting", "streaming", "minimized", "occluded", "secure-desktop", "locked", "error":
		return true
	default:
		return false
	}
}

// WindowRateSample reports per-window host capture/encode/send metrics.
type WindowRateSample struct {
	Slot       uint8    `json:"slot"`
	Epoch      uint32   `json:"epoch"`
	WindowID   uint64   `json:"windowId"`
	Width      int      `json:"width,omitempty"`
	Height     int      `json:"height,omitempty"`
	TargetBps  int      `json:"targetBps"`
	SentBps    int      `json:"sentBps"`
	FPS        float64  `json:"fps"`
	CaptureFPS *float64 `json:"captureFps,omitempty"`
	EncodeFPS  *float64 `json:"encodeFps,omitempty"`
	CaptureMs  float64  `json:"captureMs,omitempty"`
	EncodeMs   float64  `json:"encodeMs,omitempty"`
	Codec      string   `json:"codec,omitempty"`
	Encoder    string   `json:"encoder,omitempty"`
	Capture    string   `json:"capture,omitempty"`
}

// WindowMessage is exchanged on the window-v1 DataChannel and native pipe.
type WindowMessage struct {
	Kind       string             `json:"kind"`
	ID         string             `json:"id,omitempty"`
	Available  bool               `json:"available,omitempty"`
	MaxSlots   int                `json:"maxSlots,omitempty"`
	MainPaused bool               `json:"mainPaused,omitempty"`
	Paused     bool               `json:"paused,omitempty"`
	Codec      string             `json:"codec,omitempty"`
	Slot       uint8              `json:"slot,omitempty"`
	Epoch      uint32             `json:"epoch,omitempty"`
	WindowID   uint64             `json:"windowId,omitempty"`
	Width      int                `json:"width,omitempty"`
	Height     int                `json:"height,omitempty"`
	Reason     string             `json:"reason,omitempty"`
	Error      string             `json:"error,omitempty"`
	Windows    []WindowInfo       `json:"windows,omitempty"`
	Icons      map[string]string  `json:"icons,omitempty"`
	KnownIcons []string           `json:"knownIcons,omitempty"`
	Streams    []WindowStream     `json:"streams,omitempty"`
	Budget     int                `json:"budget,omitempty"`
	Estimate   int                `json:"estimate,omitempty"`
	Stats      []WindowRateSample `json:"stats,omitempty"`
}

func (m WindowMessage) ValidRequest() bool {
	switch m.Kind {
	case "window-list-request":
		if len(m.ID) > 48 || len(m.KnownIcons) > 128 {
			return false
		}
		for _, k := range m.KnownIcons {
			if len(k) == 0 || len(k) > 64 {
				return false
			}
		}
		return true
	case "window-open":
		return m.WindowID != 0
	case "window-close":
		return m.Slot >= 1 && m.Slot <= WindowSlots && m.Epoch != 0
	case "window-keyframe":
		return m.Slot >= 1 && m.Slot <= WindowSlots
	case "window-resize":
		return m.Slot >= 1 && m.Slot <= WindowSlots && m.Epoch != 0 &&
			m.Width >= 120 && m.Width <= 7680 && m.Height >= 80 && m.Height <= 4320
	case "window-focus":
		return m.Slot >= 1 && m.Slot <= WindowSlots && m.Epoch != 0
	case "window-main-pause":
		return true
	default:
		return false
	}
}

func (m WindowMessage) ValidHostMessage() bool {
	if len(m.Error) > 200 || len(m.Reason) > 64 || len(m.ID) > 48 {
		return false
	}
	switch m.Kind {
	case "window-state":
		if m.MaxSlots < 0 || m.MaxSlots > WindowSlots || len(m.Streams) > WindowSlots {
			return false
		}
		seenSlots := make(map[uint8]bool, len(m.Streams))
		seenWindows := make(map[uint64]bool, len(m.Streams))
		for _, stream := range m.Streams {
			if !stream.Valid() || seenSlots[stream.Slot] || seenWindows[stream.WindowID] {
				return false
			}
			seenSlots[stream.Slot] = true
			seenWindows[stream.WindowID] = true
		}
		return true
	case "window-list":
		if len(m.Windows) > 256 {
			return false
		}
		for _, w := range m.Windows {
			if !w.Valid() {
				return false
			}
		}
		return true
	case "window-icons":
		if len(m.Icons) > 32 {
			return false
		}
		for key, b64 := range m.Icons {
			if len(key) == 0 || len(key) > 64 || len(b64) > 12288 {
				return false
			}
		}
		return true
	case "window-closed":
		return m.Slot >= 1 && m.Slot <= WindowSlots && m.Epoch != 0 && m.WindowID != 0
	case "window-error":
		return len(m.Error) > 0
	case "window-stats":
		if m.Budget < 0 || m.Estimate < 0 || len(m.Stats) > WindowSlots {
			return false
		}
		for _, s := range m.Stats {
			if s.Slot < 1 || s.Slot > WindowSlots || s.Epoch == 0 || s.WindowID == 0 ||
				s.TargetBps < 0 || s.SentBps < 0 || s.FPS < 0 ||
				(s.CaptureFPS != nil && *s.CaptureFPS < 0) || (s.EncodeFPS != nil && *s.EncodeFPS < 0) {
				return false
			}
		}
		return true
	default:
		return false
	}
}

func AdvertiseWindowRemote(sdp string) string {
	for _, line := range strings.SplitAfter(sdp, "\n") {
		if strings.HasPrefix(line, "t=") && strings.HasSuffix(line, "\n") {
			return strings.Replace(sdp, line, line+windowAttributeV2+"\r\n", 1)
		}
	}
	return sdp
}

func SupportsWindowRemote(sdp string) bool {
	for _, line := range strings.Split(sdp, "\n") {
		if strings.HasPrefix(line, "m=") {
			return false
		}
		trimmed := strings.TrimSuffix(line, "\r")
		if trimmed == windowAttributeV2 || trimmed == windowAttributeV1 {
			return true
		}
	}
	return false
}

func SupportsWindowRemoteV2(sdp string) bool {
	for _, line := range strings.Split(sdp, "\n") {
		if strings.HasPrefix(line, "m=") {
			return false
		}
		if strings.TrimSuffix(line, "\r") == windowAttributeV2 {
			return true
		}
	}
	return false
}

func PackWindowFrame(slot uint8, epoch uint32, data []byte) []byte {
	packet := make([]byte, WindowHeader+len(data))
	packet[0] = slot
	binary.BigEndian.PutUint32(packet[1:], epoch)
	copy(packet[WindowHeader:], data)
	return packet
}

func ParseWindowFrame(data []byte) (slot uint8, epoch uint32, video []byte, ok bool) {
	if len(data) <= WindowHeader || data[0] < 1 || data[0] > WindowSlots {
		return
	}
	slot, epoch = data[0], binary.BigEndian.Uint32(data[1:])
	return slot, epoch, data[WindowHeader:], epoch != 0
}

var windowStreamUUID = []byte("ORWindowStream01")

func MarkWindowFrame(data []byte, epoch uint32) []byte {
	return MarkWindowFrameCodec(data, epoch, IsHEVC(data))
}

func MarkWindowFrameCodec(data []byte, epoch uint32, hevc bool) []byte {
	marker := seiMarkerCodec(hevc, windowStreamUUID, strconv.AppendUint(nil, uint64(epoch), 10))
	return append(marker, data...)
}

func WindowFrameEpoch(data []byte) uint32 {
	var epoch uint32
	seiPayloads(data, windowStreamUUID, func(body []byte) bool {
		value, err := strconv.ParseUint(string(body), 10, 32)
		epoch = uint32(value)
		return err == nil && epoch != 0
	})
	return epoch
}
