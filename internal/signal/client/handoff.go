// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package client

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/http/httptrace"
	"sync"
	"time"

	"github.com/coder/websocket"
)

type routeDialer func(context.Context, string, string) (net.Conn, error)

const handoffTimeout = 1500 * time.Millisecond

// handoffRoutes remembers only authenticated TLS upgrade destinations across
// a viewer rebuild. An Android network handle cannot borrow a different network's
// DNS answer. Keep the two most recent networks, with a hard expiry.
type handoffRoutes struct {
	mu     sync.Mutex
	recent [2]handoffDestination
}
type handoffDestination struct {
	network        uint64
	addr, endpoint string
	until          time.Time
}

func (h *handoffRoutes) remember(network uint64, addr, endpoint string, now time.Time) {
	if network == 0 || addr == "" {
		return
	}
	ip, port, err := net.SplitHostPort(endpoint)
	_, wanted, addrErr := net.SplitHostPort(addr)
	if err != nil || addrErr != nil || wanted != port || !net.ParseIP(ip).IsGlobalUnicast() || net.ParseIP(ip).IsPrivate() {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.recent[0].network != network {
		h.recent[1] = h.recent[0]
	}
	h.recent[0] = handoffDestination{network, addr, endpoint, now.Add(90 * time.Second)}
}
func (h *handoffRoutes) lookup(network uint64, addr string, now time.Time) string {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, entry := range h.recent {
		if entry.network == network && entry.addr == addr && now.Before(entry.until) {
			return entry.endpoint
		}
	}
	return ""
}

var recentRoutes handoffRoutes

func DialHandoff(ctx context.Context, origin, token string, network uint64, stage func(string)) (*websocket.Conn, error) {
	return recentRoutes.dial(ctx, origin, token, network, stage)
}

// dial races transport upgrades only. The viewer sends exactly one
// authenticated join, after the losing upgrade has been cancelled.
func (h *handoffRoutes) dial(ctx context.Context, origin, token string, network uint64, stage func(string)) (*websocket.Conn, error) {
	direct, _ := initialAddress(origin, network)
	var mu sync.Mutex
	closed := false
	defer func() { mu.Lock(); closed = true; mu.Unlock() }()
	winner := func(second bool) {
		mu.Lock()
		defer mu.Unlock()
		closed = true
		if second {
			stage("backup_dial_won")
		} else {
			stage("dial_won")
		}
	}
	return raceUpgrade(ctx, 300*time.Millisecond, winner, func(attempt context.Context, second bool) (*websocket.Conn, error) {
		mark := func(name string) {
			mu.Lock()
			defer mu.Unlock()
			if closed || attempt.Err() != nil {
				return
			}
			if second {
				name = "backup_" + name
			}
			stage(name)
		}
		mark("dial_start")
		headers := make(http.Header)
		headers.Set("Authorization", "Bearer "+token)
		var endpoint string
		var endpointMu sync.Mutex
		trace := &httptrace.ClientTrace{
			GotConn: func(info httptrace.GotConnInfo) {
				endpointMu.Lock()
				endpoint = info.Conn.RemoteAddr().String()
				endpointMu.Unlock()
			},
			TLSHandshakeStart: func() { mark("tls_start") },
			TLSHandshakeDone: func(_ tls.ConnectionState, err error) {
				if err == nil {
					mark("tls_ready")
				} else {
					mark("tls_failed")
				}
			},
			GotFirstResponseByte: func() { mark("upgrade_response") },
		}
		fresh := handoffRoute(attempt, network, second, mark)
		route := func(ctx context.Context, proto, addr string) (net.Conn, error) {
			if !second {
				if c := wifiSocket.take(addr, network); c != nil {
					mark("preconnected")
					return c, nil
				}
			}
			// Leave primary DNS, SNI, certificate checks and HTTP Host unchanged.
			// Only the delayed backup may reuse the prior resolved address.
			if second && addr == direct {
				if cached := h.lookup(network, addr, time.Now()); cached != "" {
					mark("dns_cached")
					return fresh(ctx, proto, cached)
				}
			}
			return fresh(ctx, proto, addr)
		}
		ws, err := dialWithRoute(httptrace.WithClientTrace(attempt, trace), origin, "controller", &websocket.DialOptions{HTTPHeader: headers}, route)
		if err == nil && direct != "" && !second {
			endpointMu.Lock()
			h.remember(network, direct, endpoint, time.Now())
			endpointMu.Unlock()
		}
		if errors.Is(attempt.Err(), context.DeadlineExceeded) {
			mu.Lock()
			if !closed {
				if second {
					stage("backup_dial_timeout")
				} else {
					stage("dial_timeout")
				}
			}
			mu.Unlock()
		}
		return ws, err
	})
}

func raceUpgrade(ctx context.Context, delay time.Duration, winner func(bool), dial func(context.Context, bool) (*websocket.Conn, error)) (*websocket.Conn, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	type result struct {
		conn   *websocket.Conn
		second bool
		err    error
	}
	results := make(chan result)
	start := func(second bool) {
		go func() {
			attempt, stop := context.WithTimeout(ctx, handoffTimeout)
			defer stop()
			conn, err := dial(attempt, second)
			select {
			case results <- result{conn, second, err}:
			case <-ctx.Done():
				if conn != nil {
					conn.CloseNow()
				}
			}
		}()
	}
	start(false)
	timer := time.NewTimer(delay)
	defer timer.Stop()
	backup := timer.C
	active := 1
	for {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-backup:
			backup = nil
			active++
			start(true)
		case r := <-results:
			active--
			if r.err == nil {
				winner(r.second)
				return r.conn, nil
			}
			// A server refusal, proxy policy or invalid certificate is definitive.
			var networkError net.Error
			if !errors.As(r.err, &networkError) && !errors.Is(r.err, context.DeadlineExceeded) {
				return nil, r.err
			}
			if backup != nil {
				backup = nil
				active++
				start(true)
			}
			if active == 0 {
				return nil, r.err
			}
		}
	}
}
