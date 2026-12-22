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

// Package winsvc is the OpenRemote Windows service: running as SYSTEM, it starts
// the desktop helper (OpenRemoteDesktopHelper.exe) in the console session for the app's
// host sessions, so the lock screen, the sign-in screen and UAC prompts can
// be seen and controlled. Other platforms have no service.
package winsvc

import (
	"errors"
	"regexp"
)

// Name is the service's stable key in the Windows Service Control Manager.
const Name = "OpenRemote"

// PipeName is where the app asks the service for a helper.
const PipeName = `\\.\pipe\openremote-service`

// Request is one line from the app: start a helper that serves Desk, turn
// the virtual display "on" (Width×Height preferred) or "off", or raise
// Ctrl+Alt+Del (SAS) for a viewer.
type Request struct {
	Desk    string   `json:"desk,omitempty"`
	Display string   `json:"display,omitempty"`
	Width   int      `json:"width,omitempty"`
	Height  int      `json:"height,omitempty"`
	Count   int      `json:"count,omitempty"`
	Modes   [][2]int `json:"modes,omitempty"`
	SAS     bool     `json:"sas,omitempty"`
}

// Reply: the helper's process ID, or why not.
type Reply struct {
	PID   uint32 `json:"pid,omitempty"`
	Error string `json:"error,omitempty"`
}

var deskPipe = regexp.MustCompile(`^\\\\\.\\pipe\\openremote-desk-[0-9a-f]{16,64}$`)

// ValidRequest: exactly one of a helper, a virtual display change or SAS.
func ValidRequest(r Request) bool {
	if r.SAS {
		return r.Desk == "" && r.Display == "" && r.Width == 0 && r.Height == 0 && r.Count == 0 && len(r.Modes) == 0
	}
	if r.Display != "" {
		if r.Desk != "" {
			return false
		}
		if r.Display == "off" {
			return r.Count == 0 && r.Width == 0 && r.Height == 0 && len(r.Modes) == 0
		}
		if r.Display != "on" || r.Count < 0 || r.Count > 4 || len(r.Modes) > 8 {
			return false
		}
		if r.Width != 0 || r.Height != 0 {
			if !validVDDSize(r.Width, r.Height) {
				return false
			}
		}
		for _, m := range r.Modes {
			if !validVDDSize(m[0], m[1]) {
				return false
			}
		}
		return true
	}
	return r.Count == 0 && len(r.Modes) == 0 && ValidDeskPipe(r.Desk)
}

// ValidDeskPipe accepts the app's per-session pipe names only.
func ValidDeskPipe(name string) bool { return deskPipe.MatchString(name) }

// ErrUnsupported: not Windows.
var ErrUnsupported = errors.New("the OpenRemote service runs on Windows only")
