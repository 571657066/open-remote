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

// IsTailnetInterface reports whether iface belongs to a Tailscale tailnet.
// The reliable, cross-platform signal is an address in 100.64.0.0/10: Windows
// may localize the adapter name and not set FlagPointToPoint, macOS uses utunN
// shared with other VPNs, and Linux names it tailscale*. Match by address first,
// then by the "tailscale" name prefix as a fallback.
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
	for _, a := range addrs {
		if nw, ok := a.(*net.IPNet); ok && IsTailnetIP(nw.IP) {
			return true
		}
	}
	return strings.HasPrefix(strings.ToLower(name), "tailscale")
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
