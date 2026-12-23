// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"net"
	"os"
	"strings"
	"sync"
	"time"
)

type legacyProxyKey struct{}

// LegacyProxyContext confines 0.2.5's last-hop XFF handling to the shipped
// layouts. Never resolve DNS in http.Server's accept loop or cache a container
// address across connections (Compose can reassign it on restart).
func LegacyProxyContext(listen, dir string, explicit net.IP) func(context.Context, net.Conn) context.Context {
	if explicit != nil {
		return nil
	}
	local := listen == "127.0.0.1:8080" && dir == "/var/lib/openremote"
	if !local {
		if listen != ":8080" || dir != "/var/lib/open-remote/accounts" {
			return nil
		}
		if _, err := os.Stat("/.dockerenv"); err != nil {
			return nil
		}
	}
	return func(ctx context.Context, c net.Conn) context.Context {
		peer, ok := c.RemoteAddr().(*net.TCPAddr)
		if !ok {
			return ctx
		}
		check := sync.OnceValue(func() bool {
			if local {
				return peer.IP.Equal(net.IPv4(127, 0, 0, 1))
			}
			if !peer.IP.IsPrivate() {
				return false
			}
			timeout, cancel := context.WithTimeout(ctx, 250*time.Millisecond)
			defer cancel()
			resolver := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
				return (&net.Dialer{}).DialContext(ctx, network, "127.0.0.11:53")
			}}
			return composeCaddy(timeout, resolver, peer.IP)
		})
		return context.WithValue(ctx, legacyProxyKey{}, check)
	}
}

type composeDNS interface {
	LookupAddr(context.Context, string) ([]string, error)
	LookupHost(context.Context, string) ([]string, error)
}

func composeCaddy(ctx context.Context, dns composeDNS, peer net.IP) bool {
	// Check the local service alias first. Never reverse-resolve arbitrary
	// client addresses that might be forwarded to an upstream DNS server.
	ips, err := dns.LookupHost(ctx, "caddy.")
	if err != nil || len(ips) != 1 || !peer.Equal(net.ParseIP(ips[0])) {
		return false
	}
	names, err := dns.LookupAddr(ctx, peer.String())
	if err != nil || len(names) != 1 {
		return false
	}
	name, network, ok := strings.Cut(strings.TrimSuffix(names[0], "."), ".")
	project, okDefault := strings.CutSuffix(network, "_default")
	return ok && okDefault && project != "" && (name == project+"-caddy-1" || name == project+"_caddy_1")
}
