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

package hostinfo

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestStripHostnameDomainSuffix(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"Mac.lan", "Mac"},
		{"Mac.LAN", "Mac"},
		{"Studio-Mac.local", "Studio-Mac"},
		{"Studio-Mac.local.", "Studio-Mac"},
		{"box.home.arpa", "box"},
		{"dev.localdomain", "dev"},
		{"nas.home.lan", "nas"},
		{"workstation.internal", "workstation"},
		{"示例笔记本", "示例笔记本"},
		{"Workstation 2.0", "Workstation 2.0"},
		{"  host.local  ", "host"},
	}
	for _, tc := range cases {
		if got := StripHostnameDomainSuffix(tc.in); got != tc.want {
			t.Errorf("StripHostnameDomainSuffix(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestParseMachineInfoPrettyHostname(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want string
	}{
		{
			name: "double quoted with spaces and CJK",
			in:   "# machine info\nICON_NAME=computer-laptop\nPRETTY_HOSTNAME=\"Demo's 工作站 2.0\"\n",
			want: "Demo's 工作站 2.0",
		},
		{
			name: "single quoted",
			in:   "PRETTY_HOSTNAME='Office Linux'\n",
			want: "Office Linux",
		},
		{
			name: "escaped quotes",
			in:   "PRETTY_HOSTNAME=\"My \\\"Pro\\\" Box\"\n",
			want: `My "Pro" Box`,
		},
		{
			name: "unquoted with escaped space",
			in:   "PRETTY_HOSTNAME=My\\ Workstation\n",
			want: "My Workstation",
		},
		{
			name: "missing or commented",
			in:   "# PRETTY_HOSTNAME=Ignored\nCHASSIS=desktop\n",
			want: "",
		},
	}
	for _, tc := range cases {
		if got := ParseMachineInfoPrettyHostname(tc.in); got != tc.want {
			t.Errorf("%s: got %q, want %q", tc.name, got, tc.want)
		}
	}
}

func TestFormatDeviceNameAndUTF8Truncation(t *testing.T) {
	// ComputerName preserves dots (stripDomain = false).
	if got := FormatDeviceName("Workstation 2.0.lan", false, 48); got != "Workstation 2.0.lan" {
		t.Fatalf("explicit computer name altered: %q", got)
	}
	// Hostname fallback strips DHCP suffix (stripDomain = true).
	if got := FormatDeviceName("Mac.lan", true, 48); got != "Mac" {
		t.Fatalf("hostname fallback not stripped: %q", got)
	}
	// Rejects loopback placeholders.
	for _, bad := range []string{"", "   ", "localhost", "LOCALHOST.localdomain", " localhost.LOCAL. ", "127.0.0.1.lan", "127.0.0.1", "::1"} {
		if got := FormatDeviceName(bad, true, 48); got != "" {
			t.Errorf("FormatDeviceName(%q) = %q, want empty", bad, got)
		}
	}
	// Rune-safe truncation for multi-byte CJK names.
	longCJK := strings.Repeat("电脑", 30) // 60 runes, 180 bytes
	got := FormatDeviceName(longCJK, false, 48)
	if !utf8.ValidString(got) {
		t.Fatalf("truncated string is invalid UTF-8: %q", got)
	}
	if len([]rune(got)) != 48 {
		t.Fatalf("truncated rune length = %d, want 48", len([]rune(got)))
	}
}
