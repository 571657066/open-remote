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

package lan

import (
	"context"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/coder/websocket"
	sig "github.com/pepedd864/open-remote/internal/signal/client"
	"github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/sdp/v3"
)

type message = proto.Message
type worker struct {
	ws   *websocket.Conn
	in   chan message
	done chan struct{}
}

func (w *worker) next(ctx context.Context, kind string, timeout time.Duration) (message, bool) {
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	select {
	case <-ctx.Done():
	case <-timer.C:
	case m, ok := <-w.in:
		return m, ok && m.Kind == kind
	}
	return message{}, false
}
func (w *worker) write(ctx context.Context, m message) error {
	c, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	return sig.Write(c, w.ws, m)
}
func (n *node) bridge(rw http.ResponseWriter, r *http.Request) {
	role := strings.TrimPrefix(r.URL.Path, "/api/account/")
	hosts := n.workers[role]
	viewer := r.URL.Path == "/api/controller"
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || r.Header.Get("Origin") != "" || len(token) != 64 || (!viewer && (hosts == nil || token != n.hostToken)) {
		http.Error(rw, "forbidden", http.StatusForbidden)
		return
	}
	var dest identity
	if viewer {
		n.mu.Lock()
		for _, p := range n.peers {
			if p.token == token {
				dest = p
				break
			}
		}
		n.mu.Unlock()
		if dest.ID == "" {
			http.Error(rw, "forbidden", http.StatusForbidden)
			return
		}
	}
	ws, err := websocket.Accept(rw, r, nil)
	if err != nil {
		return
	}
	defer ws.CloseNow()
	ws.SetReadLimit(proto.MessageLimit)
	ctx, cancel := context.WithCancel(n.ctx)
	defer cancel()
	w := &worker{ws: ws, in: make(chan message, 4), done: make(chan struct{})}
	go func() {
		defer close(w.in)
		defer cancel()
		for {
			m, e := sig.Read(ctx, ws)
			if e != nil {
				return
			}
			select {
			case w.in <- m:
			case <-ctx.Done():
				return
			default:
				return
			}
		}
	}()
	if viewer {
		if err := n.outgoing(ctx, w, dest); err != nil {
			_ = w.write(ctx, message{Kind: "error", Error: "局域网设备未连接、忙碌或已拒绝请求"})
		}
		return
	}
	reg, ok := w.next(ctx, "register", 6*time.Second)
	if !ok || reg.Device == nil || reg.Device.ID != n.self.ID || !reg.Device.Accepts {
		return
	}
	if role == "terminal" {
		hosts = n.term(reg.Source)
		if hosts == nil {
			return
		}
	}
	if w.write(ctx, message{Kind: "ready", LAN: true}) != nil {
		return
	}
	select {
	case <-ctx.Done():
		return
	case hosts <- w:
	}
	select {
	case <-n.ctx.Done():
	case <-w.done:
	}
}
func (n *node) term(id string) chan *worker {
	n.mu.Lock()
	defer n.mu.Unlock()
	if _, ok := n.peers[id]; !ok {
		return nil
	}
	if n.terminals[id] == nil {
		n.terminals[id] = make(chan *worker)
	}
	return n.terminals[id]
}
func roleFor(mode string) string {
	switch mode {
	case proto.ModeView, proto.ModeControl:
		return "host"
	case proto.ModeTerminal:
		return "terminal"
	case proto.ModeFiles:
		return "files"
	}
	return ""
}
func validGrant(mode string, m message) bool {
	if m.Mode != mode && !(mode == proto.ModeControl && m.Mode == proto.ModeView) {
		return false
	}
	switch m.Mode {
	case proto.ModeControl:
		return true
	case proto.ModeView:
		return !m.Clipboard
	case proto.ModeTerminal:
		return !m.Files && !m.Audio && !m.Clipboard
	case proto.ModeFiles:
		return m.Files && !m.Audio && !m.Clipboard
	}
	return false
}
func accept(m message, profile string) message {
	return message{Kind: "accepted", Mode: m.Mode, Profile: profile, Audio: m.Audio, Clipboard: m.Clipboard, Files: m.Files, LAN: true}
}
func (n *node) outgoing(ctx context.Context, w *worker, p identity) error {
	join, ok := w.next(ctx, "join", 8*time.Second)
	if !ok || join.Target != p.ID || join.Source != n.self.ID || roleFor(join.Mode) == "" || join.RelayOnly || join.AssistTarget != "" || join.Code != "" {
		return errDenied
	}
	n.mu.Lock()
	address := n.address[p.ID]
	n.mu.Unlock()
	return n.dial(address, func(c *wire) error {
		if !n.track(c, p.ID) || c.pin != p.Pin {
			return errDenied
		}
		cancel := context.AfterFunc(ctx, func() { c.Close() })
		defer cancel()
		if c.write(hello{Kind: "session", Device: n.self, Target: p.ID, Mode: join.Mode, Profile: join.Profile}) != nil || w.write(ctx, message{Kind: "waiting"}) != nil {
			return errDenied
		}
		c.SetReadDeadline(time.Now().Add(60 * time.Second))
		var grant message
		if c.read(&grant) != nil {
			return errDenied
		}
		if grant.Kind == "handoff" && roleFor(join.Mode) == "host" {
			if ctx.Err() != nil || c.write(message{Kind: "handoff-ready"}) != nil {
				return errDenied
			}
			grant = message{}
			if c.read(&grant) != nil {
				return errDenied
			}
		}
		if grant.Kind == "busy" || grant.Kind == "denied" {
			desc := "设备正在被其他设备使用，请稍后重试"
			if grant.Kind == "denied" {
				desc = "对方未同意本次连接，原会话已保留"
			}
			return w.write(ctx, message{Kind: "error", Error: desc})
		}
		if grant.Kind != "accepted" || !validGrant(join.Mode, grant) {
			return errDenied
		}
		return n.exchange(w, c, accept(grant, join.Profile), false, nil)
	})
}
func (n *node) incoming(c *wire, p identity, h hello) error {
	role := roleFor(h.Mode)
	if role == "" {
		return errDenied
	}
	if _, ok := proto.VideoProfile(h.Profile); !ok && role == "host" {
		return errDenied
	}
	var slot *desktopSession
	var approved string
	if role == "host" {
		var err error
		slot, approved, err = n.reserveDesktop(c, p, h.Mode)
		if err != nil {
			return err
		}
		defer n.releaseDesktop(slot)
		if approved != "" {
			h.Mode = approved
		}
	}
	n.emit(event{"kind": "prepare", "role": role, "id": p.ID})
	hosts := n.workers[role]
	if role == "terminal" {
		hosts = n.term(p.ID)
	}
	var w *worker
	select {
	case <-n.ctx.Done():
		return n.ctx.Err()
	case w = <-hosts:
	case <-time.After(7 * time.Second):
		return errDenied
	}
	defer close(w.done)
	if !n.track(c, p.ID) {
		return errDenied
	}
	n.mu.Lock()
	auto := n.automatic[p.ID]
	n.mu.Unlock()
	req := message{Kind: "request", LAN: true, Verified: (auto || approved != "") && role == "host", Mode: h.Mode, Profile: h.Profile, Source: p.ID, Requester: &proto.DeviceLabel{Name: p.Name, Platform: p.Platform}}
	if w.write(n.ctx, req) != nil {
		return errDenied
	}
	approval, ok := w.next(n.ctx, "approval", 46*time.Second)
	if !ok || !validGrant(h.Mode, approval) || !n.track(c, p.ID) {
		return errDenied
	}
	grant := accept(approval, h.Profile)
	if c.write(grant) != nil {
		return errDenied
	}
	return n.exchange(w, c, grant, true, slot)
}

// Accept only UDP host candidates on the authenticated TCP path, including
// on multi-homed computers. Never forward arbitrary URLs or TURN credentials.
func description(m message, kind string, ip net.IP) (message, error) {
	if m.Kind != kind || len(m.SDP) > 64<<10 {
		return message{}, errDenied
	}
	var desc sdp.SessionDescription
	if desc.Unmarshal([]byte(m.SDP)) != nil {
		return message{}, errDenied
	}
	found := false
	check := func(attrs []sdp.Attribute) bool {
		for _, a := range attrs {
			if !strings.EqualFold(a.Key, "candidate") {
				continue
			}
			f := strings.Fields(a.Value)
			if len(f) < 8 || !strings.EqualFold(f[2], "udp") || !ip.Equal(net.ParseIP(f[4])) || f[6] != "typ" || f[7] != "host" {
				return false
			}
			found = true
		}
		return true
	}
	if !check(desc.Attributes) {
		return message{}, errDenied
	}
	for _, d := range desc.MediaDescriptions {
		if !check(d.Attributes) {
			return message{}, errDenied
		}
	}
	if !found {
		return message{}, errDenied
	}
	return message{Kind: kind, SDP: m.SDP}, nil
}
func (n *node) exchange(w *worker, c *wire, grant message, host bool, slot *desktopSession) error {
	ctx := n.ctx
	local := c.LocalAddr().(*net.TCPAddr).IP
	remote := c.RemoteAddr().(*net.TCPAddr).IP
	grant.LANIP = local.String()
	if e := w.write(ctx, grant); e != nil {
		return e
	}
	for _, kind := range []string{"offer", "answer"} {
		if (kind == "offer") == host {
			m, ok := w.next(ctx, kind, 25*time.Second)
			if !ok {
				return errDenied
			}
			msg, err := description(m, kind, local)
			if err != nil {
				return err
			}
			if err := c.write(msg); err != nil {
				return err
			}
		} else {
			c.SetReadDeadline(time.Now().Add(25 * time.Second))
			var m message
			if err := c.read(&m); err != nil {
				return err
			}
			msg, err := description(m, kind, remote)
			if err != nil {
				return err
			}
			if err := w.write(ctx, msg); err != nil {
				return err
			}
		}
	}
	var replace <-chan struct{}
	if slot != nil {
		n.mu.Lock()
		slot.ready = true
		replace = slot.replace
		n.mu.Unlock()
	}
	// Hold authorization for the entire session, including after ICE succeeds.
	// A revoked peer closes the socket and both helpers immediately.
	end := make(chan message, 1)
	go func() {
		var m message
		c.SetReadDeadline(time.Now().Add(25 * time.Second))
		for c.read(&m) == nil && m.Kind == "ping" {
			m = message{}
			c.SetReadDeadline(time.Now().Add(25 * time.Second))
		}
		end <- m
	}()
	ticker := time.NewTicker(8 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-replace:
			end := message{Kind: "end", ErrorCode: proto.ErrTakenOver}
			_ = w.write(ctx, end)
			_ = c.write(end)
			return nil
		case m := <-w.in:
			_ = c.write(message{Kind: "end", ErrorCode: m.ErrorCode})
			return nil
		case m := <-end:
			_ = w.write(ctx, message{Kind: "end", ErrorCode: m.ErrorCode})
			return nil
		case <-ticker.C:

			if c.write(message{Kind: "ping"}) != nil {
				return nil
			}
		}
	}
}
