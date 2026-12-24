// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// Package tailnet recognizes Tailscale's virtual network so two peers that both
// run Tailscale can use OpenRemote's account-free LAN pairing and direct WebRTC
// path over their tailnet. Tailscale already provides a WireGuard-encrypted,
// authenticated mesh; OpenRemote's own pairing still requires the 6-digit human
// comparison and TLS ed25519 pin check before any trust is granted.
package tailnet

import (
	"net"
	"net/netip"
	"strings"
)

// prefix is Tailscale's default CGNAT address space (RFC 6598).
var prefix = netip.MustParsePrefix("100.64.0.0/10")

// IsTailnetIP reports whether ip falls in Tailscale's default address space.
func IsTailnetIP(ip net.IP) bool {
	addr, ok := netip.AddrFromSlice(ip)
	if !ok {
		return false
	}
	addr = addr.Unmap()
	return addr.Is4() && prefix.Contains(addr)
}

// IsTailnetInterface reports whether iface looks like a Tailscale interface.
// Linux and Windows name it "tailscale*"; macOS uses "utunN" (shared with other
// VPNs), so for utun / point-to-point interfaces we also require an address in
// 100.64.0.0/10. This avoids treating unrelated VPN or CGNAT interfaces as a
// tailnet.
func IsTailnetInterface(iface *net.Interface) bool {
	if iface == nil {
		return false
	}
	addrs, err := iface.Addrs()
	if err != nil {
		addrs = nil
	}
	return isTailnetInterface(iface.Name, iface.Flags, addrs)
}

func isTailnetInterface(name string, flags net.Flags, addrs []net.Addr) bool {
	lower := strings.ToLower(name)
	if strings.HasPrefix(lower, "tailscale") {
		return true
	}
	if !strings.HasPrefix(lower, "utun") && flags&net.FlagPointToPoint == 0 {
		return false
	}
	for _, a := range addrs {
		if nw, ok := a.(*net.IPNet); ok && IsTailnetIP(nw.IP) {
			return true
		}
	}
	return false
}

// HasTailnetInterface reports whether this host is on a Tailscale tailnet.
func HasTailnetInterface() bool {
	ifaces, err := net.Interfaces()
	if err != nil {
		return false
	}
	for i := range ifaces {
		if ifaces[i].Flags&net.FlagUp == 0 || ifaces[i].Flags&net.FlagLoopback != 0 {
			continue
		}
		if IsTailnetInterface(&ifaces[i]) {
			return true
		}
	}
	return false
}
