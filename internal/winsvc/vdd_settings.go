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

package winsvc

import (
	"fmt"
	"strings"
)

// MaxVDDSettingsEntries is the empirically measured MttVDD hard ceiling:
// MttVDD attaches monitors reliably at <= 100 <resolution> entries and fails to
// attach any monitor above 100 entries.
const MaxVDDSettingsEntries = 100

var (
	vddDesktopRates  = []int{60, 90, 120, 144, 165, 240}
	vddPresetRates   = []int{60, 120}
	vddSingle60Rates = []int{60}

	// Flagship 16:9 desktop modes that retain full high-refresh coverage (60–240 Hz).
	vddFlagshipDesktopModes = [][2]int{
		{1920, 1080}, {2560, 1440}, {3840, 2160},
	}

	// Preloaded aspect-ratio, portrait, phone, and tablet modes at 60/120 Hz so
	// common ratios switch via ChangeDisplaySettingsExW without reloading MttVDD.
	vddDualRatePresetModes = [][2]int{
		// 16:9 standard tiers
		{1280, 720}, {1600, 900}, {3200, 1800},
		// 16:10
		{1280, 800}, {1920, 1200}, {2560, 1600},
		// 21:9
		{2560, 1080}, {3440, 1440},
		// 4:3
		{1280, 960}, {1440, 1080}, {1600, 1200}, {2048, 1536}, {2560, 1920},
		// 3:2
		{1440, 960}, {1800, 1200}, {2160, 1440}, {2880, 1920},
		// 9:20 phone portrait
		{720, 1600}, {900, 2000}, {1080, 2400}, {1260, 2800}, {1440, 3200},
		// 20:9 phone landscape
		{2400, 1080}, {3200, 1440},
		// 9:19.5 mainstream phone portrait (iPhone / Galaxy S)
		{1080, 2340}, {1170, 2532}, {1179, 2556}, {1206, 2622}, {1290, 2796}, {1320, 2868},
		// Mainstream tablets (iPad Air / iPad Pro 11" & 13")
		{2360, 1640}, {2420, 1668}, {2732, 2048}, {2752, 2064},
	}

	// Secondary presets at 60 Hz to maximize distinct ratio coverage within the
	// 100-entry MttVDD limit.
	vddSingleRatePresetModes = [][2]int{
		{1440, 900},
		{2556, 1179}, {2622, 1206}, {2796, 1290},
	}

	// Ultra-HD candidates kept last so tight driver tables never evict common ratios.
	vddUltraDesktopModes = []vddModeGroup{
		{size: [2]int{5120, 2880}, rates: []int{60}},
		{size: [2]int{7680, 4320}, rates: []int{240}},
	}
)

// VDDSettingsXML is the driver's vdd_settings.xml: one monitor, the wanted
// mode first (the driver offers it as preferred), then preloaded common ratios.
func VDDSettingsXML(width, height int, extraModes ...[2]int) string {
	return vddSettingsXML(width, height, 1, extraModes)
}

func validVDDSize(width, height int) bool {
	if width < 320 || height < 240 {
		return false
	}
	longSide, shortSide := width, height
	if shortSide > longSide {
		longSide, shortSide = shortSide, longSide
	}
	return longSide <= 7680 && shortSide <= 4320
}

type vddModeGroup struct {
	size  [2]int
	rates []int
}

func vddSettingsXML(width, height, count int, extraModes [][2]int) string {
	if !validVDDSize(width, height) {
		width, height = 1920, 1080
	}
	groups := make([]vddModeGroup, 0, 48)
	seen := make(map[[2]int]bool, 48)
	totalEntries := 0
	addMode := func(m [2]int, rates []int) {
		if !validVDDSize(m[0], m[1]) || seen[m] {
			return
		}
		if totalEntries+len(rates) > MaxVDDSettingsEntries {
			// Fall back to the first rate (60 Hz) when only 1 slot remains.
			if len(rates) > 1 && totalEntries+1 <= MaxVDDSettingsEntries {
				rates = rates[:1]
			} else {
				return
			}
		}
		seen[m] = true
		groups = append(groups, vddModeGroup{size: m, rates: rates})
		totalEntries += len(rates)
	}

	// Preferred mode first with full refresh rate coverage.
	addMode([2]int{width, height}, vddDesktopRates)
	for _, m := range extraModes {
		addMode(m, vddPresetRates)
	}
	for _, m := range vddFlagshipDesktopModes {
		addMode(m, vddDesktopRates)
	}
	for _, m := range vddDualRatePresetModes {
		addMode(m, vddPresetRates)
	}
	for _, m := range vddSingleRatePresetModes {
		addMode(m, vddSingle60Rates)
	}
	for _, g := range vddUltraDesktopModes {
		addMode(g.size, g.rates)
	}

	var b strings.Builder
	b.WriteString("<?xml version='1.0' encoding='utf-8'?>\n<!-- Written by OpenRemote before it enables its virtual display. -->\n")
	fmt.Fprintf(&b, "<vdd_settings>\n    <monitors>\n        <count>%d</count>\n    </monitors>\n    <gpu>\n        <friendlyname>default</friendlyname>\n    </gpu>\n    <resolutions>\n", count)
	for _, g := range groups {
		for _, rate := range g.rates {
			fmt.Fprintf(&b, "        <resolution>\n            <width>%d</width>\n            <height>%d</height>\n            <refresh_rate>%d</refresh_rate>\n        </resolution>\n", g.size[0], g.size[1], rate)
		}
	}
	b.WriteString("    </resolutions>\n    <options>\n        <CustomEdid>false</CustomEdid>\n        <PreventSpoof>false</PreventSpoof>\n        <EdidCeaOverride>false</EdidCeaOverride>\n        <HardwareCursor>true</HardwareCursor>\n        <SDR10bit>false</SDR10bit>\n        <HDRPlus>false</HDRPlus>\n        <logging>false</logging>\n        <debuglogging>false</debuglogging>\n    </options>\n</vdd_settings>\n")
	return b.String()
}
