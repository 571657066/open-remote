// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
