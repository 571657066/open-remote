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
