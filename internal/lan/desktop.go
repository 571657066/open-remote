// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package lan

import (
	"encoding/json"
	"time"

	"github.com/pepedd864/open-remote/internal/signal/proto"
)

// Exactly one desktop can own capture. A candidate cannot displace it until
// the host has approved this particular connection and the viewer is still
// there. Files and terminal connections never participate in a handoff.
type desktopSession struct {
	ready   bool // protected by node.mu
	replace chan struct{}
	done    chan struct{}
}

func (n *node) reportUsage(usage string) {
	n.mu.Lock()
	defer n.mu.Unlock()
	switch usage {
	case "", "lan", "account":
		n.usage = usage
	}
}

func (n *node) usageFor(device Device) string {
	n.mu.Lock()
	defer n.mu.Unlock()
	if p, ok := n.peers[device.ID]; ok && p.Pin == device.Pin {
		return n.usage
	}
	return ""
}

func (n *node) reserveDesktop(c *wire, p identity, mode string) (*desktopSession, string, error) {
	n.mu.Lock()
	old := n.desktop
	if n.switching || n.usage == "account" || old != nil && (!old.ready || n.usage != "lan") {
		n.mu.Unlock()
		_ = c.write(message{Kind: "busy"})
		return nil, "", errDenied
	}
	n.switching = true
	auto := n.automatic[p.ID]
	n.mu.Unlock()
	defer func() { n.mu.Lock(); n.switching = false; n.mu.Unlock() }()
	approved := ""
	if old != nil {
		approved = mode
		if !auto {
			approved = n.askReplacement(c, p, mode, old)
		}
		if approved == "" || approved != mode && !(mode == proto.ModeControl && approved == proto.ModeView) {
			_ = c.write(message{Kind: "denied"})
			return nil, "", errDenied
		}
		// Don't interrupt a session for a closed window or a timed-out approval.
		c.SetReadDeadline(time.Now().Add(4 * time.Second))
		var ack message
		if c.write(message{Kind: "handoff"}) != nil || c.read(&ack) != nil || ack.Kind != "handoff-ready" {
			return nil, "", errDenied
		}
		n.mu.Lock()
		current, known := n.peers[p.ID]
		if n.desktop != old || n.usage != "lan" || !known || current.Pin != c.pin ||
			n.active[c.Conn] != p.ID || (auto && !n.automatic[p.ID]) {
			n.mu.Unlock()
			return nil, "", errDenied
		}
		close(old.replace)
		n.mu.Unlock()
		select {
		case <-old.done:
		case <-n.ctx.Done():
			return nil, "", errDenied
		case <-time.After(5 * time.Second):
			return nil, "", errDenied
		}
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	current, known := n.peers[p.ID]
	if n.desktop != nil || n.usage == "account" || !known || current.Pin != c.pin || n.active[c.Conn] != p.ID {
		return nil, "", errDenied
	}
	n.desktop = &desktopSession{replace: make(chan struct{}), done: make(chan struct{})}
	return n.desktop, approved, nil
}

func (n *node) releaseDesktop(s *desktopSession) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.desktop == s {
		n.desktop = nil
		close(s.done)
	}
}

func (n *node) askReplacement(c *wire, p identity, mode string, old *desktopSession) string {
	id := token()[4:36]
	ch := make(chan json.RawMessage, 1)
	n.mu.Lock()
	n.replies[id] = ch
	n.mu.Unlock()
	defer func() {
		n.mu.Lock()
		delete(n.replies, id)
		n.mu.Unlock()
		n.emit(event{"kind": "handoff-ended", "ref": id})
	}()
	n.emit(event{"kind": "handoff", "ref": id, "id": p.ID, "mode": mode})
	select {
	case <-n.ctx.Done():
	case <-old.done:
	case <-time.After(38 * time.Second):
	case data := <-ch:
		var decision struct {
			Mode string `json:"mode"`
		}
		if json.Unmarshal(data, &decision) == nil && n.track(c, p.ID) {
			return decision.Mode
		}
	}
	return ""
}
