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

// Package hostinfo resolves the user-visible local computer name across
// operating systems so device registration and system info are unaffected by
// DHCP / router hostnames (such as "Mac.lan" on macOS).
package hostinfo

import (
	"os"
	"strings"
)

const MaxDeviceNameRunes = 48

var lanDomainSuffixes = []string{
	".home.arpa",
	".localdomain",
	".localnet",
	".internal",
	".local",
	".home",
	".lan",
}

// DeviceName returns the user-visible computer name on this host, falling back
// to os.Hostname() with common mDNS / DHCP domain suffixes removed.
func DeviceName() string {
	if name := FormatDeviceName(computerName(), false, MaxDeviceNameRunes); name != "" {
		return name
	}
	if host, err := os.Hostname(); err == nil {
		if name := FormatDeviceName(host, true, MaxDeviceNameRunes); name != "" {
			return name
		}
	}
	return ""
}

// DeviceNameWithFallback returns DeviceName() or fallback if unavailable.
func DeviceNameWithFallback(fallback string) string {
	if name := DeviceName(); name != "" {
		return name
	}
	return fallback
}

// StripHostnameDomainSuffix removes trailing dots and common LAN / mDNS / DHCP
// domain suffixes (.local, .lan, .localdomain, .home.arpa, .home, etc.) from a
// raw hostname fallback. Do not call this on explicit display names such as
// macOS ComputerName or Linux PRETTY_HOSTNAME.
func StripHostnameDomainSuffix(raw string) string {
	value := strings.TrimSpace(raw)
	for strings.HasSuffix(value, ".") {
		value = strings.TrimSpace(strings.TrimSuffix(value, "."))
	}
	for {
		lower := strings.ToLower(value)
		trimmed := value
		for _, suffix := range lanDomainSuffixes {
			if strings.HasSuffix(lower, suffix) {
				trimmed = strings.TrimSpace(value[:len(value)-len(suffix)])
				break
			}
		}
		if trimmed == value {
			return value
		}
		value = trimmed
	}
}

// ParseMachineInfoPrettyHostname parses PRETTY_HOSTNAME from systemd's
// /etc/machine-info (machine-info(5)).
func ParseMachineInfoPrettyHostname(content string) string {
	for _, rawLine := range strings.Split(content, "\n") {
		line := strings.TrimSpace(strings.TrimSuffix(rawLine, "\r"))
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		val, ok := strings.CutPrefix(line, "PRETTY_HOSTNAME=")
		if !ok {
			continue
		}
		val = strings.TrimSpace(val)
		if len(val) >= 2 && strings.HasPrefix(val, `"`) && strings.HasSuffix(val, `"`) {
			val = unescapeShell(val[1 : len(val)-1])
		} else if len(val) >= 2 && strings.HasPrefix(val, `'`) && strings.HasSuffix(val, `'`) {
			val = val[1 : len(val)-1]
		} else {
			val = unescapeShell(val)
		}
		val = strings.TrimSpace(val)
		if val != "" {
			return val
		}
	}
	return ""
}

func unescapeShell(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for i := 0; i < len(s); i++ {
		if s[i] == '\\' && i+1 < len(s) {
			i++
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

// TruncateRunes truncates s to at most maxRunes Unicode code points without
// breaking multi-byte UTF-8 sequences.
func TruncateRunes(s string, maxRunes int) string {
	if maxRunes <= 0 {
		return ""
	}
	runes := []rune(s)
	if len(runes) <= maxRunes {
		return s
	}
	return string(runes[:maxRunes])
}

// FormatDeviceName cleans a raw computer name or hostname fallback, rejects
// loopback placeholders, and truncates safely by runes.
func FormatDeviceName(raw string, stripDomain bool, maxRunes int) string {
	candidate := raw
	if stripDomain {
		candidate = StripHostnameDomainSuffix(candidate)
	}
	candidate = strings.TrimSpace(candidate)
	switch strings.ToLower(candidate) {
	case "", "localhost", "127.0.0.1", "::1":
		return ""
	}
	return TruncateRunes(candidate, maxRunes)
}
