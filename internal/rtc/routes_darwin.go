// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
