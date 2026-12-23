// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
