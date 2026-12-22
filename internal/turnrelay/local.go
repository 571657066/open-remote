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

package turnrelay

import (
	"net"
	"sync"

	"github.com/pion/turn/v4"
)

// localRelayGenerator keeps traffic between its own allocations on the host
// and translates the local hop back to the addresses advertised by TURN.
type localRelayGenerator struct {
	*turn.RelayAddressGeneratorPortRange
	localIP     net.IP
	mu          sync.RWMutex
	allocations map[int]*localRelayConn
}

func (g *localRelayGenerator) AllocatePacketConn(network string, requestedPort int) (net.PacketConn, net.Addr, error) {
	conn, address, err := g.RelayAddressGeneratorPortRange.AllocatePacketConn(network, requestedPort)
	if err != nil {
		return nil, nil, err
	}
	port := address.(*net.UDPAddr).Port // The port-range generator allocates UDP sockets.
	local := &localRelayConn{PacketConn: conn, generator: g, port: port}
	g.mu.Lock()
	g.allocations[port] = local
	g.mu.Unlock()
	return local, address, nil
}

type localRelayConn struct {
	net.PacketConn
	generator *localRelayGenerator
	port      int
}

func (c *localRelayConn) WriteTo(packet []byte, peer net.Addr) (int, error) {
	g := c.generator
	if addr, ok := peer.(*net.UDPAddr); ok && addr.IP.Equal(g.RelayAddress) {
		g.mu.RLock()
		if g.allocations[addr.Port] != nil {
			defer g.mu.RUnlock()
			return c.PacketConn.WriteTo(packet, &net.UDPAddr{IP: g.localIP, Port: addr.Port})
		}
		g.mu.RUnlock()
	}
	return c.PacketConn.WriteTo(packet, peer)
}

func (c *localRelayConn) ReadFrom(packet []byte) (int, net.Addr, error) {
	n, peer, err := c.PacketConn.ReadFrom(packet)
	g := c.generator
	if addr, ok := peer.(*net.UDPAddr); err == nil && ok && addr.IP.Equal(g.localIP) {
		g.mu.RLock()
		local := g.allocations[addr.Port] != nil
		g.mu.RUnlock()
		if local {
			peer = &net.UDPAddr{IP: g.RelayAddress, Port: addr.Port}
		}
	}
	return n, peer, err
}

func (c *localRelayConn) Close() error {
	g := c.generator
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.allocations[c.port] == c {
		delete(g.allocations, c.port)
	}
	return c.PacketConn.Close()
}
