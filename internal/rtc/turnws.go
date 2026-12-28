// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"golang.org/x/net/proxy"

	"github.com/pepedd864/open-remote/internal/fnosgw"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

// NeedsTurnWSTunnel reports whether the signaling server advertised its
// loopback TURN TCP bridge (turn:127.0.0.1:...?transport=tcp). In that mode the
// TCP socket is tunneled through the signaling WebSocket /api/turn-ws instead
// of dialing TCP directly, so only the HTTPS server port needs to be exposed.
func NeedsTurnWSTunnel(servers []sigproto.ICEServer) bool {
	for _, srv := range servers {
		for _, raw := range srv.URLs {
			lower := strings.ToLower(raw)
			if !strings.HasPrefix(lower, "turn:") || !strings.Contains(lower, "transport=tcp") {
				continue
			}
			hostPort := strings.TrimPrefix(lower, "turn:")
			if q := strings.IndexByte(hostPort, '?'); q >= 0 {
				hostPort = hostPort[:q]
			}
			host, _, err := net.SplitHostPort(hostPort)
			if err == nil && (host == "127.0.0.1" || host == "localhost") {
				return true
			}
		}
	}
	return false
}

func turnWSEndpoint(origin string) (string, error) {
	u, err := url.Parse(origin)
	if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return "", fmt.Errorf("invalid server origin for TURN WebSocket tunnel")
	}
	switch u.Scheme {
	case "https":
		u.Scheme = "wss"
	case "http":
		ip := net.ParseIP(u.Hostname())
		if u.Hostname() != "localhost" && (ip == nil || !ip.IsLoopback()) {
			return "", fmt.Errorf("TURN WebSocket tunnel requires HTTPS origin")
		}
		u.Scheme = "ws"
	default:
		return "", fmt.Errorf("unsupported origin scheme %q", u.Scheme)
	}
	u.Path = strings.TrimRight(u.Path, "/") + "/api/turn-ws"
	u.RawPath = ""
	return u.String(), nil
}

// TurnWSDialer returns a proxy.Dialer for SettingEngine.SetICEProxyDialer that
// opens every TURN TCP connection through wss://<origin>/api/turn-ws.
func TurnWSDialer(origin, token string) (proxy.Dialer, error) {
	endpoint, err := turnWSEndpoint(origin)
	if err != nil {
		return nil, err
	}
	return &turnWSDialer{endpoint: endpoint, token: token}, nil
}

type turnWSDialer struct {
	endpoint string
	token    string
}

func (d *turnWSDialer) Dial(_, _ string) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	headers := make(http.Header)
	if d.token != "" {
		headers.Set("Authorization", "Bearer "+d.token)
	}
	oldCookie := fnosgw.CookieFor(d.endpoint)
	if oldCookie != "" {
		headers.Set("Cookie", oldCookie)
	}
	ws, _, err := websocket.Dial(ctx, d.endpoint, &websocket.DialOptions{HTTPHeader: headers})
	if err != nil && (oldCookie != "" || strings.HasPrefix(d.endpoint, "wss://")) {
		refreshCtx, rcancel := context.WithTimeout(context.Background(), 20*time.Second)
		newCookie, rerr := fnosgw.RefreshForServer(refreshCtx, d.endpoint)
		rcancel()
		if rerr == nil && newCookie != "" && newCookie != oldCookie {
			headers.Set("Cookie", newCookie)
			ws, _, err = websocket.Dial(ctx, d.endpoint, &websocket.DialOptions{HTTPHeader: headers})
		}
	}
	if err != nil {
		return nil, err
	}
	ws.SetReadLimit(turnWSMaxFrame)
	lifeCtx, cancelLife := context.WithCancel(context.Background())
	nc := websocket.NetConn(lifeCtx, ws, websocket.MessageBinary)
	return &turnWSTunnelConn{Conn: nc, ws: ws, cancel: cancelLife}, nil
}

const turnWSMaxFrame = 64 << 10

type turnWSTunnelConn struct {
	net.Conn
	ws     *websocket.Conn
	cancel context.CancelFunc
	once   sync.Once
}

// LocalAddr returns a TCP address because Pion's ICE TCP relay gatherer
// asserts net.Addr to *net.TCPAddr on proxied TURN connections.
func (c *turnWSTunnelConn) LocalAddr() net.Addr {
	return &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0}
}

func (c *turnWSTunnelConn) RemoteAddr() net.Addr {
	return &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 443}
}

func (c *turnWSTunnelConn) Close() error {
	c.once.Do(func() {
		_ = c.ws.CloseNow()
		c.cancel()
	})
	_ = c.Conn.Close()
	return nil
}
