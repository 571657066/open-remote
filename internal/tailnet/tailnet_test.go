// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package tailnet

import (
	"net"
	"testing"
)

func TestIsTailnetIP(t *testing.T) {
	yes := []string{"100.64.0.1", "100.88.0.1", "100.88.123.45", "100.100.100.100", "100.127.255.254"}
	no := []string{"100.63.255.255", "100.128.0.1", "10.0.0.1", "192.168.1.1", "8.8.8.8", "::1", ""}
	for _, s := range yes {
		if !IsTailnetIP(net.ParseIP(s)) {
			t.Errorf("expected tailnet IP: %s", s)
		}
	}
	for _, s := range no {
		if IsTailnetIP(net.ParseIP(s)) {
			t.Errorf("expected non-tailnet IP: %s", s)
		}
	}
}

func TestIsTailnetInterfacePure(t *testing.T) {
	tailnetAddr := &net.IPNet{IP: net.ParseIP("100.80.1.2"), Mask: net.CIDRMask(32, 32)}
	lanAddr := &net.IPNet{IP: net.ParseIP("192.168.1.5"), Mask: net.CIDRMask(24, 32)}

	cases := []struct {
		name  string
		iface string
		flags net.Flags
		addrs []net.Addr
		want  bool
	}{
		{"linux tailscale0", "tailscale0", net.FlagUp | net.FlagPointToPoint, nil, true},
		{"windows Tailscale", "Tailscale", net.FlagUp, nil, true},
		{"macos utun with tailnet addr", "utun3", net.FlagUp | net.FlagPointToPoint, []net.Addr{tailnetAddr}, true},
		{"macos utun without tailnet addr", "utun3", net.FlagUp | net.FlagPointToPoint, []net.Addr{lanAddr}, false},
		{"windows localized adapter with tailnet addr", "以太网 2", net.FlagUp | net.FlagBroadcast, []net.Addr{tailnetAddr}, true},
		{"point-to-point with tailnet addr", "tun0", net.FlagUp | net.FlagPointToPoint, []net.Addr{tailnetAddr}, true},
		{"nic with tailnet addr", "eth0", net.FlagUp, []net.Addr{tailnetAddr}, true},
		{"docker bridge", "docker0", net.FlagUp, nil, false},
		{"empty", "", 0, nil, false},
	}
	for _, c := range cases {
		if got := isTailnetInterface(c.iface, c.flags, c.addrs); got != c.want {
			t.Errorf("%s: got %v want %v", c.name, got, c.want)
		}
	}
}
