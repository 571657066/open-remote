// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
