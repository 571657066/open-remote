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
	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
	"net"
)

// Snapshot once per connection, never cache a route across connections.
// Keep on-link LAN routes even when a different NIC owns the default route.
func routedInterfaces() func(string) bool {
	rib, err := route.FetchRIB(unix.AF_UNSPEC, route.RIBTypeRoute, 0)
	if err != nil {
		return usableInterface
	}
	entries, err := route.ParseRIB(route.RIBTypeRoute, rib)
	if err != nil {
		return usableInterface
	}
	up := map[int]bool{}
	for _, entry := range entries {
		m, ok := entry.(*route.RouteMessage)
		if !ok || m.Flags&unix.RTF_UP == 0 || m.Flags&(unix.RTF_REJECT|unix.RTF_BLACKHOLE|unix.RTF_HOST) != 0 || len(m.Addrs) == 0 {
			continue
		}
		var ip net.IP
		switch a := m.Addrs[unix.RTAX_DST].(type) {
		case *route.Inet4Addr:
			ip = a.IP[:]
		case *route.Inet6Addr:
			ip = a.IP[:]
		}
		if ip.IsUnspecified() || ip.IsGlobalUnicast() {
			up[m.Index] = true
		}
	}
	return func(name string) bool {
		if !usableInterface(name) {
			return false
		}
		iface, err := net.InterfaceByName(name)
		return err == nil && (iface.Flags&net.FlagLoopback != 0 || len(up) == 0 || up[iface.Index])
	}
}
