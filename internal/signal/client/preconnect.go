// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package client

import (
	"context"
	"net"
	"net/http"
	"net/url"
	"sync"
	"time"

	"github.com/pepedd864/open-remote/internal/appenv"
)

// One uncredentialed TCP connection may cross a viewer replacement. A network
// handle, host or port mismatch always falls through to a fresh bound dial.
type pendingSocket struct {
	sync.Mutex
	address string
	handle  uint64
	conn    net.Conn
}

var wifiSocket pendingSocket

func (p *pendingSocket) put(addr string, handle uint64, conn net.Conn, lifetime time.Duration) {
	p.Lock()
	old := p.conn
	p.address, p.handle, p.conn = addr, handle, conn
	p.Unlock()
	if old != nil {
		old.Close()
	}
	time.AfterFunc(lifetime, func() {
		p.Lock()
		if p.conn != conn {
			p.Unlock()
			return
		}
		p.conn = nil
		p.Unlock()
		conn.Close()
	})
}

func (p *pendingSocket) take(addr string, handle uint64) net.Conn {
	p.Lock()
	defer p.Unlock()
	if handle == 0 || p.address != addr || p.handle != handle {
		return nil
	}
	conn := p.conn
	p.conn = nil
	return conn
}

// PreconnectWiFi starts DNS and TCP only. No token or HTTP data goes over a
// non-default network. Never skip an explicit proxy or replace a live session.
func PreconnectWiFi(ctx context.Context, origin string, handle uint64) {
	if handle == 0 || appenv.Get("PROXY_MODE") != "" {
		return
	}
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.User != nil || u.Hostname() == "" {
		return
	}
	if proxy, e := http.ProxyFromEnvironment(&http.Request{URL: u}); e != nil || proxy != nil {
		return
	}
	port := u.Port()
	if port == "" {
		port = "443"
	}
	addr := net.JoinHostPort(u.Hostname(), port)
	go func() {
		dial, stop := context.WithTimeout(ctx, handoffTimeout)
		defer stop()
		c, e := handoffRoute(dial, handle, false, func(string) {})(dial, "tcp", addr)
		if e == nil {
			wifiSocket.put(addr, handle, c, 2*time.Second)
		}
	}()
}
