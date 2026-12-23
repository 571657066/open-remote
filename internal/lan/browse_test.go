// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
