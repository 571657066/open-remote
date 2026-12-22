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

package rtc

import (
	"errors"
	"net"

	"github.com/pion/stun/v3"
	"github.com/pion/transport/v5"
)

var errPrivateRelayPeer = errors.New("relay cannot reach a private address")

// A public TURN server refuses permissions for private peers, and Pion does
// not remember the refusal. With renomination enabled it asks again for every
// relay pair on each check, waiting one server round trip per address while it
// holds the ICE loop. Latency samples and anything else that needs that loop
// then stall for hundreds of milliseconds. Fail these requests locally.
func refusedByRelay(message []byte, server net.Addr) bool {
	if len(message) < 20 || message[0] != 0 || message[1] != 0x08 { // CreatePermission request
		return false
	}
	host, _, err := net.SplitHostPort(server.String())
	if err != nil || privateIP(net.ParseIP(host)) {
		return false // A relay inside this network may serve private peers.
	}
	m := &stun.Message{Raw: message}
	if m.Decode() != nil {
		return false
	}
	peers := 0
	for _, a := range m.Attributes {
		if a.Type != stun.AttrXORPeerAddress {
			continue
		}
		// XORMappedAddress decodes the first match, so give it one at a time.
		one := &stun.Message{TransactionID: m.TransactionID, Attributes: stun.Attributes{a}}
		var peer stun.XORMappedAddress
		if peer.GetFromAs(one, stun.AttrXORPeerAddress) != nil || !privateIP(peer.IP) {
			return false
		}
		peers++
	}
	return peers > 0
}

func privateIP(ip net.IP) bool {
	return ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast()
}

type relayPacketConn struct{ net.PacketConn }

func (c relayPacketConn) WriteTo(p []byte, to net.Addr) (int, error) {
	if refusedByRelay(p, to) {
		return 0, errPrivateRelayPeer
	}
	return c.PacketConn.WriteTo(p, to)
}

// Pion writes one whole TURN message per call on a stream relay.
type relayTCPConn struct{ transport.TCPConn }

func (c relayTCPConn) Write(p []byte) (int, error) {
	if refusedByRelay(p, c.RemoteAddr()) {
		return 0, errPrivateRelayPeer
	}
	return c.TCPConn.Write(p)
}
