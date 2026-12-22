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
	"net/netip"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func TestServiceEndpoints(t *testing.T) {
	const host = "my-computer.local."
	const instance = "OpenRemote-42100._openremote._tcp.local."
	ip := netip.MustParseAddr("192.168.1.42")
	header := func(name string) dnsmessage.ResourceHeader {
		return dnsmessage.ResourceHeader{Name: dnsmessage.MustNewName(name), Class: dnsmessage.ClassINET, TTL: 10}
	}
	message := func() dnsmessage.Message {
		return dnsmessage.Message{
			Header:  dnsmessage.Header{Response: true, Authoritative: true},
			Answers: []dnsmessage.Resource{{Header: header(serviceName), Body: &dnsmessage.PTRResource{PTR: dnsmessage.MustNewName(instance)}}},
			Additionals: []dnsmessage.Resource{
				{Header: header(instance), Body: &dnsmessage.SRVResource{Port: 42100, Target: dnsmessage.MustNewName(host)}},
				{Header: header("My-Computer.local."), Body: &dnsmessage.AResource{A: ip.As4()}},
			},
		}
	}
	parse := func(msg dnsmessage.Message) []netip.AddrPort {
		packet, err := msg.Pack()
		if err != nil {
			t.Fatal(err)
		}
		return serviceEndpoints(packet, ip)
	}
	if got := parse(message()); len(got) != 1 || got[0] != netip.AddrPortFrom(ip, 42100) {
		t.Fatalf("service endpoint: %v", got)
	}
	for name, change := range map[string]func(*dnsmessage.Message){
		"third party": func(m *dnsmessage.Message) {
			m.Additionals[1].Body = &dnsmessage.AResource{A: [4]byte{192, 168, 1, 99}}
		},
		"different service": func(m *dnsmessage.Message) { m.Answers[0].Header = header("_printer._tcp.local.") },
		"other target":      func(m *dnsmessage.Message) { m.Additionals[0].Header = header("Another." + serviceName) },
		"missing address":   func(m *dnsmessage.Message) { m.Additionals = m.Additionals[:1] },
		"expired":           func(m *dnsmessage.Message) { m.Additionals[0].Header.TTL = 0 },
		"invalid port":      func(m *dnsmessage.Message) { m.Additionals[0].Body.(*dnsmessage.SRVResource).Port = 0 },
		"request":           func(m *dnsmessage.Message) { m.Response = false },
		"truncated":         func(m *dnsmessage.Message) { m.Truncated = true },
	} {
		t.Run(name, func(t *testing.T) {
			msg := message()
			change(&msg)
			if len(parse(msg)) != 0 {
				t.Error("unexpected discovery")
			}
		})
	}
	if len(serviceEndpoints([]byte("invalid"), ip)) != 0 {
		t.Fatal("malformed response")
	}
}
