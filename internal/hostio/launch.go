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

import "regexp"

var appIDRule = regexp.MustCompile(`^(mac|win):[a-f0-9]{16,32}$`)

// LaunchMessage is exchanged over the launch-v1 DataChannel on control
// sessions: the viewer asks the host to open a previously scanned app by its
// opaque AppID, and the host answers with the outcome.
type LaunchMessage struct {
	Kind   string `json:"kind"`
	ID     string `json:"id,omitempty"`
	AppID  string `json:"appId,omitempty"`
	OK     bool   `json:"ok,omitempty"`
	Status string `json:"status,omitempty"`
	Error  string `json:"error,omitempty"`
}

// ValidAppID accepts deterministic host-assigned IDs ("mac:<hex>", "win:<hex>").
func ValidAppID(id string) bool { return appIDRule.MatchString(id) }

// ValidLaunchRequest checks a viewer's "launch-app" message.
func ValidLaunchRequest(m LaunchMessage) bool {
	return m.Kind == "launch-app" && ValidQualityID(m.ID) && ValidAppID(m.AppID)
}

// ValidLaunchResult checks a host's "launch-result" message.
func ValidLaunchResult(m LaunchMessage) bool {
	if m.Kind != "launch-result" || !ValidQualityID(m.ID) || len(m.Error) > 160 {
		return false
	}
	if m.AppID != "" && !ValidAppID(m.AppID) {
		return false
	}
	switch m.Status {
	case "", "launched", "activated", "launched_locked":
		return true
	default:
		return false
	}
}
