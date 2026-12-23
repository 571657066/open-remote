// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build windows

package hostinfo

import (
	"strings"

	"golang.org/x/sys/windows"
)

func computerName() string {
	if name := queryComputerNameEx(windows.ComputerNamePhysicalDnsHostname); name != "" {
		return name
	}
	var size uint32 = windows.MAX_COMPUTERNAME_LENGTH + 1
	buf := make([]uint16, size)
	if err := windows.GetComputerName(&buf[0], &size); err == nil && size > 0 {
		return strings.TrimSpace(windows.UTF16ToString(buf[:size]))
	}
	return ""
}

func queryComputerNameEx(format uint32) string {
	var size uint32
	_ = windows.GetComputerNameEx(format, nil, &size)
	if size == 0 {
		return ""
	}
	buf := make([]uint16, size)
	if err := windows.GetComputerNameEx(format, &buf[0], &size); err != nil || size == 0 {
		return ""
	}
	return strings.TrimSpace(windows.UTF16ToString(buf[:size]))
}
