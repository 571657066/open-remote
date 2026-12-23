// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build darwin || ios

package viewer

import "golang.org/x/sys/unix"

// CLOCK_UPTIME_RAW and DispatchTime.uptimeNanoseconds share the boot uptime
// clock and both exclude sleep. This is a viewer-local IPC timestamp.
func localMonotonicNS() int64 {
	var ts unix.Timespec
	if unix.ClockGettime(unix.CLOCK_UPTIME_RAW, &ts) != nil {
		return 0
	}
	return ts.Sec*1_000_000_000 + ts.Nsec
}
