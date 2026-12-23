// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build !windows

package devicetools

import "syscall"

func enableBroadcast(raw syscall.RawConn) error {
	var operationErr error
	if err := raw.Control(func(fd uintptr) {
		operationErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_BROADCAST, 1)
	}); err != nil {
		return err
	}
	return operationErr
}
