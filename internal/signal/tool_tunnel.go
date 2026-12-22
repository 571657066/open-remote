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
	"net/http"
	"strings"
	"time"

	"github.com/coder/websocket"
)

const toolStreamTimeout = 8 * time.Second
const toolChunkBytes = 64 << 10

type toolTunnel struct {
	owner, host identity
	port        int
	expires     time.Time
	ctx         context.Context
	cancel      context.CancelFunc
	timer       *time.Timer
	streams     int
}

type toolStream struct {
	tunnel  *toolTunnel
	ready   chan *websocket.Conn
	done    chan struct{}
	claimed bool
}

func (b *broker) createToolTunnel(w http.ResponseWriter, job *toolJob) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.toolHostLocked(job.receiver) == nil || !b.config.Accounts.alive(job.sender) {
		accountError(w, 409, "目标设备或当前登录已失效")
		return
	}
	count := 0
	for _, tunnel := range b.toolTunnels {
		if tunnel.owner.User == job.sender.User {
			count++
		}
	}
	if count >= 4 || len(b.toolTunnels) >= 64 {
		accountError(w, 429, "端口映射数量已达上限")
		return
	}
	id := job.event.ID
	ctx, cancel := context.WithCancel(context.Background())
	tunnel := &toolTunnel{owner: job.sender, host: job.receiver, port: job.event.Port,
		expires: time.Now().Add(toolTunnelTime), ctx: ctx, cancel: cancel}
	tunnel.timer = time.AfterFunc(toolTunnelTime, func() {
		b.mu.Lock()
		defer b.mu.Unlock()
		b.removeToolTunnelLocked(id)
	})
	b.toolTunnels[id] = tunnel
	writeJSON(w, 201, map[string]any{"id": id, "expires": tunnel.expires.Unix()})
}

func (b *broker) removeToolTunnelLocked(id string) {
	if tunnel := b.toolTunnels[id]; tunnel != nil {
		delete(b.toolTunnels, id)
		tunnel.timer.Stop()
		tunnel.cancel()
	}
}

func (b *broker) stopToolTunnel(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	b.mu.Lock()
	id := r.PathValue("id")
	if tunnel := b.toolTunnels[id]; tunnel != nil && tunnel.owner.key == owner.key {
		b.removeToolTunnelLocked(id)
	}
	b.mu.Unlock()
	w.WriteHeader(204)
}

func (b *broker) acceptToolSocket(w http.ResponseWriter, r *http.Request) (*websocket.Conn, func()) {
	select {
	case b.connections <- struct{}{}:
	default:
		accountError(w, 429, "设备连接过多")
		return nil, nil
	}
	ws, err := websocket.Accept(w, r, nil)
	if err != nil {
		<-b.connections
		return nil, nil
	}
	ws.SetReadLimit(toolChunkBytes)
	return ws, func() {
		_ = ws.CloseNow()
		<-b.connections
	}
}

func (b *broker) connectToolTunnel(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	if !strings.EqualFold(r.Header.Get("Upgrade"), "websocket") {
		accountError(w, 400, "需要 WebSocket 连接")
		return
	}
	streamID, err := randomHex(16)
	if err != nil {
		accountError(w, 503, "无法创建映射连接")
		return
	}
	b.mu.Lock()
	tunnel := b.toolTunnels[r.PathValue("id")]
	if tunnel == nil || tunnel.owner.key != owner.key || time.Now().After(tunnel.expires) ||
		!b.config.Accounts.alive(owner) {
		b.mu.Unlock()
		accountError(w, 404, "端口映射已结束")
		return
	}
	host := b.toolHostLocked(tunnel.host)
	if host == nil || tunnel.streams >= 8 || len(b.toolStreams) >= 64 {
		b.mu.Unlock()
		accountError(w, 409, "目标设备不可用或映射连接过多")
		return
	}
	stream := &toolStream{tunnel: tunnel, ready: make(chan *websocket.Conn, 1), done: make(chan struct{})}
	event := toolEvent{ID: streamID, Operation: "stream", Port: tunnel.port, Tunnel: r.PathValue("id")}
	select {
	case host.tools <- event:
		b.toolStreams[streamID] = stream
		tunnel.streams++
	default:
		b.mu.Unlock()
		accountError(w, 503, "目标设备繁忙")
		return
	}
	b.mu.Unlock()
	defer func() {
		b.mu.Lock()
		delete(b.toolStreams, streamID)
		tunnel.streams--
		close(stream.done)
		b.mu.Unlock()
	}()
	viewer, closeViewer := b.acceptToolSocket(w, r)
	if viewer == nil {
		return
	}
	defer closeViewer()
	select {
	case hostSocket := <-stream.ready:
		b.forwardToolStream(tunnel, viewer, hostSocket)
	case <-tunnel.ctx.Done():
	case <-time.After(toolStreamTimeout):
	}
}

func (b *broker) connectToolStream(w http.ResponseWriter, r *http.Request) {
	owner, ok := b.config.Accounts.authenticate(r.Header.Get("Authorization"))
	if !ok {
		accountError(w, 401, "请重新登录")
		return
	}
	b.mu.Lock()
	stream := b.toolStreams[r.PathValue("id")]
	if stream == nil || stream.claimed || stream.tunnel.host.key != owner.key ||
		stream.tunnel.ctx.Err() != nil || b.toolHostLocked(owner) == nil {
		b.mu.Unlock()
		accountError(w, 404, "映射连接已结束")
		return
	}
	stream.claimed = true
	b.mu.Unlock()
	host, closeHost := b.acceptToolSocket(w, r)
	if host == nil {
		return
	}
	defer closeHost()
	select {
	case stream.ready <- host:
		select {
		case <-stream.done:
		case <-stream.tunnel.ctx.Done():
		}
	case <-stream.done:
	case <-stream.tunnel.ctx.Done():
	}
}

func (b *broker) forwardToolStream(tunnel *toolTunnel, viewer, host *websocket.Conn) {
	ctx, cancel := context.WithCancel(tunnel.ctx)
	defer cancel()
	for _, conn := range []*websocket.Conn{viewer, host} {
		ready, stop := context.WithTimeout(ctx, 3*time.Second)
		err := conn.Write(ready, websocket.MessageText, []byte("ready"))
		stop()
		if err != nil {
			return
		}
	}
	results := make(chan bool, 2)
	forward := func(from, to *websocket.Conn) {
		for {
			kind, data, err := from.Read(ctx)
			eof := kind == websocket.MessageText && string(data) == "eof"
			if err != nil || kind != websocket.MessageBinary && !eof {
				results <- false
				return
			}
			send, stop := context.WithTimeout(ctx, 10*time.Second)
			err = to.Write(send, kind, data)
			stop()
			if err != nil || eof {
				results <- err == nil
				return
			}
		}
	}
	go forward(viewer, host)
	go forward(host, viewer)
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for completed := 0; completed < 2; {
		select {
		case graceful := <-results:
			if !graceful {
				return
			}
			completed++
		case <-ticker.C:
			b.mu.Lock()
			ok := b.config.Accounts.alive(tunnel.owner) && b.toolHostLocked(tunnel.host) != nil
			b.mu.Unlock()
			if !ok {
				return
			}
		case <-ctx.Done():
			return
		}
	}
}
