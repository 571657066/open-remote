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
	"encoding/json"
	"net"
	"net/netip"
	"time"

	"github.com/pepedd864/open-remote/internal/devicetools"
)

// A small allowlist, independent of the account API. There are no forwarded
// URLs, filesystem paths, shell commands or port mappings in this protocol.
func service(op string) bool {
	switch op {
	case "profile", "catalog", "restart", "shutdown":
		return true
	}
	return false
}

const maxReply = 512 << 10

type response struct {
	Data json.RawMessage            `json:"data"`
	Wake *devicetools.WakeInterface `json:"wake,omitempty"`
}

func (n *node) handleService(c *wire, p identity, op string) error {
	if !service(op) {
		return errDenied
	}
	id := token()[4:36]
	ch := make(chan json.RawMessage, 1)
	n.mu.Lock()
	if len(n.replies) >= 8 {
		n.mu.Unlock()
		return errDenied
	}
	n.replies[id] = ch
	n.mu.Unlock()
	defer func() { n.mu.Lock(); delete(n.replies, id); n.mu.Unlock() }()
	n.emit(event{"kind": "request", "ref": id, "id": p.ID, "operation": op})
	select {
	case <-n.ctx.Done():
		return n.ctx.Err()
	case <-time.After(45 * time.Second):
		return errDenied
	case result := <-ch:
		if len(result) == 0 || len(result) > maxReply || !n.track(c, p.ID) {
			return errDenied
		}
		reply := response{Data: result}
		if op == "profile" {
			for _, iface := range devicetools.Interfaces() {
				prefix, err := netip.ParsePrefix(iface.Address)
				if err == nil && net.IP(prefix.Addr().AsSlice()).Equal(c.LocalAddr().(*net.TCPAddr).IP) {
					reply.Wake = &iface
					break
				}
			}
		}
		return c.write(reply)
	}
}
func (n *node) call(cmd command) event {
	out := event{"kind": "result", "ref": cmd.Ref, "id": cmd.ID}
	p, ok := n.peer(cmd.ID)
	if !ok {
		return out
	}
	if cmd.Operation == "wake" {
		ctx, cancel := context.WithTimeout(n.ctx, 3*time.Second)
		defer cancel()
		if cmd.Wake.Valid() && devicetools.Wake(ctx, cmd.Wake) == nil {
			out["data"] = event{}
		}
		return out
	}
	if !service(cmd.Operation) {
		return out
	}
	n.mu.Lock()
	address := n.address[p.ID]
	n.mu.Unlock()
	_ = n.dial(address, func(c *wire) error {
		if c.pin != p.Pin || !n.track(c, p.ID) {
			return errDenied
		}
		if c.write(hello{Kind: "service", Device: n.self, Target: p.ID, Mode: cmd.Operation}) != nil {
			return errDenied
		}
		// Only an authenticated, requested reply may exceed the SDP size limit.
		c.scan.Buffer(nil, maxReply+1024)
		c.SetReadDeadline(time.Now().Add(48 * time.Second))
		var reply response
		if c.read(&reply) != nil || len(reply.Data) > maxReply || !n.track(c, p.ID) {
			return errDenied
		}
		out["data"] = reply.Data
		if cmd.Operation == "profile" && reply.Wake != nil && reply.Wake.Valid() {
			prefix, _ := netip.ParsePrefix(reply.Wake.Address)
			if net.IP(prefix.Addr().AsSlice()).Equal(c.RemoteAddr().(*net.TCPAddr).IP) {
				out["wake"] = reply.Wake
			}
		}
		return nil
	})
	return out
}
