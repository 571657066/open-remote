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

// SessionSettings are the host-side session controls the viewer can change
// from its control centre: the privacy screen, locking when the session
// ends, and the host's speakers.
//
// The viewer sends "set-session" with the settings it wants (Volume -1
// leaves the volume alone); the host applies what it can and answers with
// "session-state", the settings now in effect. The host also sends an
// unsolicited "session-state" when the session starts and whenever its own
// state changes (someone turned the volume up locally).
type SessionSettings struct {
	// Privacy: "off", "black" (the host's own screens go black) or "blur"
	// (they show a frosted veil). Either way the local keyboard and mouse
	// stop working and the viewer still sees the real screen.
	Privacy string `json:"privacy"`
	// LockOnEnd locks the host when the session ends.
	LockOnEnd bool `json:"lockOnEnd"`
	// Muted silences the host's speakers while the session runs (the viewer
	// still hears the system sound); RestoreSound puts the host's mute and
	// volume back as the session found them when it ends.
	Muted        bool `json:"muted"`
	RestoreSound bool `json:"restoreSound"`
	// Volume is the host's output volume, 0–100; -1: unknown (state) or no
	// change (request).
	Volume int `json:"volume"`
	// VirtualDisplay: capture a virtual screen the host adds (for a monitor
	// that is off or missing) instead of its real one.
	VirtualDisplay bool `json:"virtualDisplay"`
	// What this host supports, in "session-state" only: "privacy", "blur",
	// "lock", "lock-now", "mute", "volume", "virtual-display", "sas",
	// "relative-mouse".
	Supports []string `json:"supports,omitempty"`
}

func validPrivacy(p string) bool { return p == "off" || p == "black" || p == "blur" }

// ValidSessionRequest checks a viewer's "set-session".
func ValidSessionRequest(m QualityMessage) bool {
	s := m.Session
	return m.Kind == "set-session" && ValidQualityID(m.ID) && s != nil && validPrivacy(s.Privacy) &&
		s.Volume >= -1 && s.Volume <= 100 && len(s.Supports) == 0
}

// ValidSessionState checks a host's "session-state".
func ValidSessionState(m QualityMessage) bool {
	s := m.Session
	if m.Kind != "session-state" || s == nil || !validPrivacy(s.Privacy) || s.Volume < -1 || s.Volume > 100 || len(s.Supports) > 9 {
		return false
	}
	if m.ID != "" && !ValidQualityID(m.ID) {
		return false
	}
	for _, f := range s.Supports {
		switch f {
		case "privacy", "blur", "lock", "lock-now", "mute", "volume", "virtual-display", "sas", "relative-mouse":
		default:
			return false
		}
	}
	return true
}
