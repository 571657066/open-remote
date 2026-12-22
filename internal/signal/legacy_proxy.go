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
