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
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"time"
)

const (
	Video         byte = 1
	Audio         byte = 2
	Command       byte = 3
	Clipboard     byte = 4
	VideoAV1      byte = 5 // Raw AV1 OBUs from the host, format-prefixed OBUs to the viewer.
	ClipboardRich byte = 6
	VideoColor    byte = 7
	// Viewer-local IPC only, negotiated by receiveTiming on connect. The first
	// eight payload bytes contain the local monotonic first-packet time in ns.
	VideoTimed       byte = 8
	VideoAV1Timed    byte = 9
	VideoMultiScreen byte = 10
	VideoWindow      byte = 11
	WindowControl    byte = 12
	MaxFrame              = 4 << 20
)

type Frame struct {
	Kind byte
	Data []byte
	At   time.Time // When it was read (set by the agent's reader; for tracing).
}

func FrameLimit(kind byte) uint32 {
	switch kind {
	case ClipboardRich:
		return ClipboardIPCMax
	case VideoColor:
		return ColorIPCMax
	case WindowControl:
		return WindowControlMax
	default:
		return MaxFrame
	}
}

func Read(r io.Reader) (Frame, error) {
	var header [5]byte
	if _, err := io.ReadFull(r, header[:]); err != nil {
		return Frame{}, err
	}
	size := binary.BigEndian.Uint32(header[1:])
	limit := FrameLimit(header[0])
	if size == 0 || size > limit || (header[0] < Video || header[0] > WindowControl) {
		return Frame{}, errors.New("invalid host frame")
	}
	if header[0] == Audio && size > 2048 || header[0] == Command && size > 8192 || header[0] == Clipboard && size > ClipboardWireMax {
		return Frame{}, errors.New("oversize host frame")
	}
	payload := make([]byte, size)
	_, err := io.ReadFull(r, payload)
	return Frame{Kind: header[0], Data: payload}, err
}

func Write(w io.Writer, f Frame) error {
	var header [5]byte
	header[0] = f.Kind
	binary.BigEndian.PutUint32(header[1:], uint32(len(f.Data)))
	if n, err := w.Write(header[:]); err != nil {
		return err
	} else if n != len(header) {
		return io.ErrShortWrite
	}
	n, err := w.Write(f.Data)
	if err == nil && n != len(f.Data) {
		return io.ErrShortWrite
	}
	return err
}

type Approval struct {
	Mode          string `json:"mode"`
	Audio         bool   `json:"audio"`
	Microphone    bool   `json:"microphone,omitempty"`
	Clipboard     bool   `json:"clipboard"`
	ClipboardV2   bool   `json:"clipboardV2,omitempty"`
	FileDirectory string `json:"fileDirectory"`
	// A Windows host confirms its selected capture backend before the offer.
	// Older workers leave this absent and keep their command-line behavior.
	MultiScreen *bool `json:"multiScreen,omitempty"`
}

// Input is a user gesture in the viewer. Native hosts map browser key names to platform key codes.
type Input struct {
	Kind         string  `json:"kind"`
	X            float64 `json:"x,omitempty"`
	Y            float64 `json:"y,omitempty"`
	AtPointer    bool    `json:"atPointer,omitempty"`
	Button       int     `json:"button,omitempty"`
	Down         bool    `json:"down,omitempty"`
	Key          string  `json:"key,omitempty"`
	Text         string  `json:"text,omitempty"`
	DX           int     `json:"dx,omitempty"`
	DY           int     `json:"dy,omitempty"`
	DisplayEpoch string  `json:"displayEpoch,omitempty"`
	RouteEpoch   string  `json:"routeEpoch,omitempty"`

	TargetDisplay    string `json:"targetDisplay,omitempty"`
	MultiScreenEpoch uint32 `json:"multiScreenEpoch,omitempty"`
	TargetWindow     uint64 `json:"targetWindow,omitempty"`
	WindowEpoch      uint32 `json:"windowEpoch,omitempty"`
}

// ForSecondDisplay permits only gestures anchored to the captured display.
func (input Input) ForSecondDisplay() bool {
	return !input.AtPointer && (input.Kind == "move" || input.Kind == "wheel" ||
		input.Kind == "click" && input.Button == 0 || input.Kind == "release")
}

func (input Input) IsMotion() bool {
	return input.Kind == "move" || input.Kind == "move-relative"
}

func ParseInput(data []byte) (Input, bool) {
	var input Input
	if len(data) == 0 || len(data) > 384 || json.Unmarshal(data, &input) != nil {
		return input, false
	}
	if (input.TargetDisplay == "") != (input.MultiScreenEpoch == 0) || input.TargetDisplay != "" && !ValidDisplayID(input.TargetDisplay) {
		return input, false
	}
	if (input.TargetWindow == 0) != (input.WindowEpoch == 0) {
		return input, false
	}
	if input.TargetDisplay != "" && input.TargetWindow != 0 {
		return input, false
	}
	validPosition := input.X >= 0 && input.X <= 1 && input.Y >= 0 && input.Y <= 1
	if input.DisplayEpoch != "" && !ValidDisplayID(input.DisplayEpoch) {
		return input, false
	}
	if input.RouteEpoch != "" && !ValidDisplayID(input.RouteEpoch) {
		return input, false
	}
	validDelta := input.DX >= -1200 && input.DX <= 1200 && input.DY >= -1200 && input.DY <= 1200
	switch input.Kind {
	case "move-relative":
		return input, validDelta && (input.DX != 0 || input.DY != 0)
	case "move":
		return input, validPosition
	case "click":
		return input, validPosition && input.Button >= 0 && input.Button <= 4
	case "wheel":
		return input, validPosition && validDelta
	case "key":
		return input, len(input.Key) > 0 && len(input.Key) <= 24
	case "text":
		return input, len(input.Text) > 0 && len(input.Text) <= 96
	case "release", "lock-now":
		return input, true
	case "sas":
		// Ctrl+Alt+Del: a Windows host asks its OpenRemote service for SendSAS.
		return input, true
	case "cursor":
		// Down: draw the host's cursor into the picture (the viewer hides its
		// own); otherwise the viewer shows its own cursor.
		return input, true
	}
	return input, false
}

// EncodeInput retains ordinary text verbatim and leaves room for the optional
// display epoch without inflating harmless '<', '>' and '&' characters.
func EncodeInput(input Input) ([]byte, error) {
	var buffer bytes.Buffer
	encoder := json.NewEncoder(&buffer)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(input); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buffer.Bytes(), []byte{'\n'}), nil
}

const ClipboardTextMax = 4096
const ClipboardWireMax = 26 << 10

type ClipboardMessage struct {
	Action string `json:"action"`
	Text   string `json:"text,omitempty"`
}

func ParseClipboard(data []byte, reply bool) (ClipboardMessage, bool) {
	var msg ClipboardMessage
	if len(data) == 0 || len(data) > ClipboardWireMax || json.Unmarshal(data, &msg) != nil || len(msg.Text) > ClipboardTextMax {
		return msg, false
	}
	if reply {
		return msg, msg.Action == "text" || msg.Action == "written" || msg.Action == "unavailable"
	}
	return msg, msg.Action == "write" || msg.Action == "read" && msg.Text == ""
}
