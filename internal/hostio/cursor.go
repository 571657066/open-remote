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
	"encoding/json"
	"image/png"
)

const CursorChannel = "cursor-v1"

// Cursor snapshots use the same bounded command frames as other native events.
const CursorMaxMessage = 8 * 1024

// Coordinates and dimensions are fractions of the captured display. Hotspot
// coordinates are fractions of the cursor image, measured from its top-left.
type CursorState struct {
	Available     bool    `json:"available"`
	Visible       bool    `json:"visible"`
	X             float64 `json:"x"`
	Y             float64 `json:"y"`
	Width         float64 `json:"width,omitempty"`
	Height        float64 `json:"height,omitempty"`
	LogicalWidth  float64 `json:"logicalWidth,omitempty"`
	LogicalHeight float64 `json:"logicalHeight,omitempty"`
	HotX          float64 `json:"hotX"`
	HotY          float64 `json:"hotY"`
	PNG           []byte  `json:"png,omitempty"`
}

type CursorMessage struct {
	Kind   string       `json:"kind"`
	Cursor *CursorState `json:"cursor"`
}

// Visible states can reuse the last visible image on the same ordered data
// channel. Hidden states can carry a complete style for local drawing.
func DecodeCursorMessage(data, previousPNG []byte) (*CursorState, bool) {
	var message CursorMessage
	if len(data) > CursorMaxMessage || json.Unmarshal(data, &message) != nil ||
		message.Kind != "cursor-state" || message.Cursor == nil {
		return nil, false
	}
	c := message.Cursor
	if !c.Visible && len(c.PNG) == 0 {
		return c, true
	}
	within := func(value float64) bool { return value >= 0 && value <= 1 }
	if !c.Available || (c.Visible && (!within(c.X) || !within(c.Y))) ||
		!within(c.HotX) || !within(c.HotY) ||
		c.Width <= 0 || c.Width > 0.5 || c.Height <= 0 || c.Height > 0.5 || len(c.PNG) > 5500 {
		return nil, false
	}
	if len(c.PNG) == 0 && len(previousPNG) != 0 {
		c.PNG = previousPNG
		return c, true
	}
	img, err := png.DecodeConfig(bytes.NewReader(c.PNG))
	return c, err == nil && img.Width <= 128 && img.Height <= 128
}
