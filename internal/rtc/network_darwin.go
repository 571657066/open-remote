// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build darwin && !ios

package rtc

import (
	"context"

	"golang.org/x/sys/unix"
)

// Watch address changes directly in the helper, including the host process.
// Ignore neighbor, multicast and route-cache churn from normal streaming.
func networkChanges(ctx context.Context) <-chan struct{} {
	fd, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		return nil
	}
	unix.CloseOnExec(fd)
	if unix.SetsockoptTimeval(fd, unix.SOL_SOCKET, unix.SO_RCVTIMEO, &unix.Timeval{Sec: 1}) != nil {
		unix.Close(fd)
		return nil
	}
	changes := make(chan struct{}, 1)
	go func() {
		defer unix.Close(fd)
		buf := make([]byte, 4096)
		for ctx.Err() == nil {
			n, e := unix.Read(fd, buf)
			if e == unix.EAGAIN || e == unix.EINTR {
				continue
			}
			if e != nil {
				return
			}
			if n >= 4 && (buf[3] == unix.RTM_NEWADDR || buf[3] == unix.RTM_DELADDR) {
				select {
				case changes <- struct{}{}:
				default:
				}
			}
		}
	}()
	return changes
}
