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

// MaxDisplayListBytes accommodates the optional timing list on a managed display.
const MaxDisplayListBytes = 32 * 1024

// DisplayMessage uses the optional display-v1 channel; peers that do not
// advertise a valid list cannot be asked to switch displays.
type DisplayMessage struct {
	Kind        string        `json:"kind"`
	Version     int           `json:"version,omitempty"`
	ID          string        `json:"id,omitempty"`
	Display     string        `json:"display,omitempty"`
	Current     string        `json:"current,omitempty"`
	Displays    []DisplayInfo `json:"displays,omitempty"`
	Error       string        `json:"error,omitempty"`
	Fatal       bool          `json:"fatal,omitempty"`
	InputEpoch  string        `json:"inputEpoch,omitempty"`
	Retryable   bool          `json:"retryable,omitempty"`
	ColorFrame  bool          `json:"colorFrame,omitempty"`
	Status      string        `json:"status,omitempty"`
	MaxVirtual  int           `json:"maxVirtual,omitempty"`
	Width       int           `json:"width,omitempty"`
	Height      int           `json:"height,omitempty"`
	Scale       int           `json:"scale,omitempty"`
	SystemScale int           `json:"systemScale,omitempty"`

	RefreshMilliHz int `json:"refreshMilliHz,omitempty"`
}

type DisplayInfo struct {
	Desktop *DesktopRect `json:"desktop,omitempty"`

	ID                   string `json:"id"`
	Name                 string `json:"name"`
	Width                int    `json:"width"`
	Height               int    `json:"height"`
	Primary              bool   `json:"primary"`
	CanSetPrimary        bool   `json:"canSetPrimary,omitempty"`
	Virtual              bool   `json:"virtual,omitempty"`
	CanRemove            bool   `json:"canRemove,omitempty"`
	CanResize            bool   `json:"canResize,omitempty"`
	Scale                int    `json:"scale,omitempty"`
	SystemScale          int    `json:"systemScale,omitempty"`
	RecommendedScale     int    `json:"recommendedScale,omitempty"`
	Scales               []int  `json:"scales,omitempty"`
	ModeID               string `json:"modeId,omitempty"`
	RefreshMilliHz       int    `json:"refreshMilliHz,omitempty"`
	ModeBackingScale     int    `json:"modeBackingScale,omitempty"`
	PixelWidth           int    `json:"pixelWidth,omitempty"`
	PixelHeight          int    `json:"pixelHeight,omitempty"`
	PointWidth           int    `json:"pointWidth,omitempty"`
	PointHeight          int    `json:"pointHeight,omitempty"`
	HiDPI                *bool  `json:"hiDPI,omitempty"`
	ActualRefreshMilliHz int    `json:"actualRefreshMilliHz,omitempty"`

	CurrentMode  *DisplayTiming      `json:"currentMode,omitempty"`
	VirtualModes []DisplayResolution `json:"virtualModes,omitempty"`
}

type DisplayTiming struct {
	Width          int `json:"width"`
	Height         int `json:"height"`
	RefreshMilliHz int `json:"refreshMilliHz"`
}

// DisplayResolution groups refresh rates for the same pixel dimensions.
type DisplayResolution struct {
	Width        int   `json:"width"`
	Height       int   `json:"height"`
	RefreshRates []int `json:"refreshRates"`
}

func validDisplaySize(width, height int) bool {
	return width >= 320 && width <= 16384 && height >= 240 && height <= 16384
}

func validDisplayRefresh(rate int) bool {
	return rate >= 1000 && rate <= 1_000_000
}

func validDisplayTimings(d DisplayInfo) bool {
	if d.CurrentMode == nil {
		return len(d.VirtualModes) == 0
	}
	if !d.Virtual || !d.CanResize || !validDisplaySize(d.CurrentMode.Width, d.CurrentMode.Height) ||
		!validDisplayRefresh(d.CurrentMode.RefreshMilliHz) || len(d.VirtualModes) > 256 {
		return false
	}
	for _, mode := range d.VirtualModes {
		if !validDisplaySize(mode.Width, mode.Height) || len(mode.RefreshRates) == 0 || len(mode.RefreshRates) > 128 {
			return false
		}
		for _, rate := range mode.RefreshRates {
			if !validDisplayRefresh(rate) {
				return false
			}
		}
	}
	return true
}

func ValidDisplayID(s string) bool {
	if len(s) == 0 || len(s) > 32 {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

func ValidDisplayList(m DisplayMessage) bool {
	if m.Kind != "list" || m.Version != 1 || len(m.Displays) < 1 || len(m.Displays) > 32 || !ValidDisplayID(m.Current) || m.MaxVirtual < 0 || m.MaxVirtual > 4 {
		return false
	}
	seen := map[string]bool{}
	for _, d := range m.Displays {
		if !ValidDisplayID(d.ID) || seen[d.ID] || len(d.Name) == 0 || len(d.Name) > 160 || d.Width < 1 || d.Width > 32768 || d.Height < 1 || d.Height > 32768 ||
			d.CanRemove && !d.Virtual || len(d.Scales) > 12 || d.ModeID != "" && !ValidModeID(d.ModeID) ||
			d.RefreshMilliHz != 0 && !validDisplayRefresh(d.RefreshMilliHz) ||
			d.ActualRefreshMilliHz != 0 && !validDisplayRefresh(d.ActualRefreshMilliHz) ||
			d.PixelWidth != 0 && (d.PixelWidth < 1 || d.PixelWidth > 32768) ||
			d.PixelHeight != 0 && (d.PixelHeight < 1 || d.PixelHeight > 32768) ||
			d.PointWidth != 0 && (d.PointWidth < 1 || d.PointWidth > 32768) ||
			d.PointHeight != 0 && (d.PointHeight < 1 || d.PointHeight > 32768) ||
			d.ModeBackingScale != 0 && (!d.Virtual || d.ModeBackingScale != 1 && d.ModeBackingScale != 2) ||
			!validDisplayTimings(d) {
			return false
		}
		for _, scale := range d.Scales {
			if scale < 100 || scale > 500 || scale%25 != 0 {
				return false
			}
		}
		seen[d.ID] = true
	}
	return seen[m.Current]
}

func ValidDisplaySelect(m DisplayMessage) bool {
	return m.Kind == "select" && ValidDisplayID(m.ID) && ValidDisplayID(m.Display)
}

func ValidDisplayRequest(m DisplayMessage) bool {
	if !ValidDisplayID(m.ID) {
		return false
	}
	size := validDisplaySize(m.Width, m.Height)
	if m.SystemScale != 0 {
		if m.Scale != 0 || (m.SystemScale != 100 && m.SystemScale != 200) {
			return false
		}
		switch m.Kind {
		case "add":
			return size && m.Display == "" && m.RefreshMilliHz == 0
		case "config":
			return ValidDisplayID(m.Display) &&
				(size || m.Width == 0 && m.Height == 0 && m.RefreshMilliHz == 0) &&
				(m.RefreshMilliHz == 0 || validDisplayRefresh(m.RefreshMilliHz))
		default:
			return false
		}
	}
	if m.RefreshMilliHz != 0 && (m.Kind != "config" || !size || m.Scale != 0 || !validDisplayRefresh(m.RefreshMilliHz)) {
		return false
	}
	validScale := m.Scale == 0 || m.Scale >= 100 && m.Scale <= 500 && m.Scale%25 == 0
	switch m.Kind {
	case "select":
		return ValidDisplaySelect(m)
	case "add":
		return size && m.Display == "" && validScale
	case "remove":
		return ValidDisplayID(m.Display)
	case "primary":
		return ValidDisplayID(m.Display) && m.Width == 0 && m.Height == 0 && m.Scale == 0
	case "config":
		return ValidDisplayID(m.Display) && (size || m.Width == 0 && m.Height == 0 && m.Scale != 0) && validScale
	default:
		return false
	}
}

// AllowsDisplayRequest checks the advertised capabilities against the latest
// screen list. The capture worker rechecks the live situation before changing it.
func AllowsDisplayRequest(list, request DisplayMessage, control bool) bool {
	if !ValidDisplayList(list) || !ValidDisplayRequest(request) {
		return false
	}
	switch request.Kind {
	case "select":
		if list.Current == request.Display {
			return false
		}
	case "add":
		count := 0
		for _, d := range list.Displays {
			if d.Virtual && (d.CanRemove || d.CanResize) {
				count++
			}
		}
		return control && count < list.MaxVirtual
	}
	for _, d := range list.Displays {
		if d.ID != request.Display {
			continue
		}
		switch request.Kind {
		case "select":
			return true
		case "remove":
			return control && d.Virtual && d.CanRemove
		case "primary":
			return control && len(list.Displays) > 1 && request.Display == list.Current && d.CanSetPrimary && !d.Primary
		case "config":
			if !control || request.Display != list.Current || request.Width != 0 && !d.CanResize ||
				request.RefreshMilliHz != 0 && d.CurrentMode == nil {
				return false
			}
			if request.SystemScale != 0 {
				return d.Virtual && d.CanResize && (d.SystemScale == 100 || d.SystemScale == 200)
			}
			if request.Scale == 0 {
				return true
			}
			// Resizing a virtual display can change its Windows DPI scale range,
			// so let the host clamp/apply the requested scale after switching mode.
			if d.Virtual && d.CanResize && request.Width != 0 {
				return true
			}
			for _, scale := range d.Scales {
				if request.Scale == scale {
					return true
				}
			}
		}
	}
	return false
}
