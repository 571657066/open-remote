// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package client

import (
	"context"
	"crypto/tls"
	"net"
	"net/http"
	"net/url"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	"github.com/pepedd864/open-remote/internal/appenv"
)

// Separate from Wi-Fi handoffs. No account data, HTTP request, controller
// slot, or device contact until the user actually opens the desktop.
var firstSocket pendingSocket
var firstGeneration atomic.Uint64

func initialAddress(origin string, network uint64) (string, bool) {
	if network == 0 || appenv.Get("PROXY_MODE") != "" {
		return "", false
	}
	if _, err := Endpoint(origin, "controller"); err != nil {
		return "", false
	}
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" {
		return "", false
	}
	if proxy, e := http.ProxyFromEnvironment(&http.Request{URL: u}); e != nil || proxy != nil {
		return "", false
	}
	port := u.Port()
	if port == "" {
		port = "443"
	}
	return net.JoinHostPort(u.Hostname(), port), true
}

// PrepareInitial is called once when an Android device detail page opens.
// A slow preparation never blocks the click. Plain HTTP and proxy routes
// always retain their original dial path.
func PrepareInitial(origin string, network uint64) {
	generation := firstGeneration.Add(1)
	go func() {
		addr, ok := initialAddress(origin, network)
		if !ok {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		c, err := initialTLS(ctx, addr, nil)
		if err != nil {
			return
		}
		if generation != firstGeneration.Load() {
			c.Close()
			return
		}
		firstSocket.put(addr, network, c, 4*time.Second)
	}()
}

func initialTLS(ctx context.Context, addr string, config *tls.Config) (net.Conn, error) {
	if config == nil {
		config = &tls.Config{}
	}
	cfg := config.Clone()
	cfg.NextProtos = []string{"http/1.1"}
	dialer := tls.Dialer{Config: cfg}
	return dialer.DialContext(ctx, "tcp", addr)
}

// A server may close an idle TLS socket without telling the application.
// Retry only an unanswered HTTP upgrade, never a join or any server response.
type initialUpgrade struct {
	warm     *http.Transport
	fallback http.RoundTripper
	retried  *atomic.Bool
}

func (u initialUpgrade) RoundTrip(r *http.Request) (*http.Response, error) {
	res, err := u.warm.RoundTrip(r)
	if err != nil && res == nil && r.Context().Err() == nil && r.Method == http.MethodGet && r.Body == nil {
		u.retried.Store(true)
		return u.fallback.RoundTrip(r)
	}
	return res, err
}

// DialInitial is only for the first account desktop connection, not recovery.
func DialInitial(ctx context.Context, origin, token string, network uint64, stage func(string)) (*websocket.Conn, error) {
	addr, ok := initialAddress(origin, network)
	if !ok {
		return DialAuthorized(ctx, origin, "controller", token)
	}
	socket := firstSocket.take(addr, network)
	if socket == nil {
		return DialAuthorized(ctx, origin, "controller", token)
	}
	return upgradeInitial(ctx, origin, addr, token, socket, http.DefaultTransport, stage)
}

func upgradeInitial(ctx context.Context, origin, addr, token string, socket net.Conn, fallback http.RoundTripper, stage func(string)) (*websocket.Conn, error) {
	var taken atomic.Bool
	// Reserve time for a fresh dial if the idle socket silently lost its route.
	tr := &http.Transport{ResponseHeaderTimeout: 1500 * time.Millisecond, DialTLSContext: func(_ context.Context, network, address string) (net.Conn, error) {
		if address != addr || !taken.CompareAndSwap(false, true) {
			return nil, net.ErrClosed
		}
		return socket, nil
	}}
	defer tr.CloseIdleConnections()
	client := newSignalHTTPClient(nil, false)
	var retried atomic.Bool
	client.Transport = initialUpgrade{warm: tr, fallback: fallback, retried: &retried}
	opts := &websocket.DialOptions{HTTPClient: client, HTTPHeader: make(http.Header)}
	opts.HTTPHeader.Set("Authorization", "Bearer "+token)
	conn, err := dial(ctx, origin, "controller", opts)
	if err != nil || !taken.Load() || retried.Load() {
		socket.Close()
	} else if stage != nil {
		stage("signal_reused")
	}
	return conn, err
}
