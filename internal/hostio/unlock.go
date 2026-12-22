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
	"net"
	"net/url"
	"strings"
	"unicode"
	"unicode/utf8"
)

const UnlockChannel = "unlock-v1"
const UnlockMessageLimit = 4096

// UnlockRequest belongs only to the authorized peer channel and local worker pipes.
type UnlockRequest struct {
	ID        string `json:"id"`
	Action    string `json:"action"`
	Principal string `json:"principal,omitempty"`
	Method    string `json:"method,omitempty"`
	Ticket    string `json:"ticket,omitempty"`
	Secret    string `json:"secret,omitempty"`
}

type UnlockReply struct {
	ID        string `json:"id"`
	Status    string `json:"status"`
	Platform  string `json:"platform,omitempty"`
	Principal string `json:"principal,omitempty"`
	Ticket    string `json:"ticket,omitempty"`
}

// SecureUnlockOrigin preserves the trust in WebRTC's peer fingerprints.
func SecureUnlockOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.Hostname() == "" || u.User != nil {
		return false
	}
	return u.Scheme == "https" ||
		(u.Scheme == "http" && net.ParseIP(u.Hostname()).IsLoopback())
}

func validUnlockPrincipal(principal string) bool {
	return len(principal) > 0 && len(principal) <= 256 && utf8.ValidString(principal) &&
		strings.IndexFunc(principal, unicode.IsControl) < 0
}

func (r UnlockRequest) Valid() bool {
	if !ValidQualityID(r.ID) {
		return false
	}
	switch r.Action {
	case "state":
		return r.Principal == "" && r.Method == "" && r.Ticket == "" && r.Secret == ""
	case "test", "unlock":
		return validUnlockPrincipal(r.Principal) && (r.Method == "password" || r.Method == "pin") &&
			len(r.Ticket) == 32 && ValidQualityID(r.Ticket) &&
			len(r.Secret) > 0 && len(r.Secret) <= 384 && utf8.ValidString(r.Secret) &&
			strings.IndexFunc(r.Secret, unicode.IsControl) < 0
	default:
		return false
	}
}

func (r UnlockReply) Valid() bool {
	if !ValidQualityID(r.ID) || (r.Ticket != "" && (len(r.Ticket) != 32 || !ValidQualityID(r.Ticket))) {
		return false
	}
	switch r.Status {
	case "locked", "unlocked":
		return (r.Platform == "windows" || r.Platform == "macos") && validUnlockPrincipal(r.Principal)
	case "success", "unavailable", "busy", "changed", "unsupported", "manual", "timeout", "already-unlocked", "already-locked":
		return r.Platform == "" && r.Principal == "" && r.Ticket == ""
	default:
		return false
	}
}
