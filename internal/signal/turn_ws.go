// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"io"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/coder/websocket"
)

const turnWSReadLimit = 64 << 10

// turnWebSocket bridges an authenticated WebSocket to the local TURN TCP server
// so WebRTC media relay works through a single HTTPS reverse-proxy port (e.g. /or).
func (b *broker) turnWebSocket(w http.ResponseWriter, r *http.Request) {
	if b.config.TurnTunnelTarget == "" {
		http.NotFound(w, r)
		return
	}
	if _, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization")); !ok {
		accountError(w, http.StatusUnauthorized, "请重新登录")
		return
	}
	select {
	case b.connections <- struct{}{}:
	default:
		accountError(w, http.StatusTooManyRequests, "设备连接过多")
		return
	}
	defer func() { <-b.connections }()

	ws, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	ws.SetReadLimit(turnWSReadLimit)

	backend, err := net.DialTimeout("tcp", b.config.TurnTunnelTarget, 5*time.Second)
	if err != nil {
		_ = ws.CloseNow()
		return
	}
	defer func() { _ = backend.Close() }()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	nc := websocket.NetConn(ctx, ws, websocket.MessageBinary)
	var once sync.Once
	shutdown := func() {
		once.Do(func() {
			cancel()
			_ = ws.CloseNow()
			_ = backend.Close()
		})
	}
	defer shutdown()

	go func() {
		_, _ = io.Copy(backend, nc)
		shutdown()
	}()
	_, _ = io.Copy(nc, backend)
	shutdown()
}
