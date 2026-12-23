// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"net"
	"net/http/httptest"
	"testing"
)

func TestRateLimitIPBehindProxy(t *testing.T) {
	b := broker{config: ServerConfig{TrustedProxy: net.ParseIP("127.0.0.1")}}
	for _, tc := range []struct{ peer, header, want string }{
		{"127.0.0.1:443", "192.0.2.1", "192.0.2.1"},
		{"127.0.0.2:443", "192.0.2.1", "127.0.0.2"},
		{"127.0.0.1:443", "192.0.2.1, 192.0.2.2", "127.0.0.1"},
	} {
		req := httptest.NewRequest("GET", "/", nil)
		req.RemoteAddr = tc.peer
		req.Header.Set("X-Real-IP", tc.header)
		if got := b.requestIP(req); got != tc.want {
			t.Errorf("peer %s header %q: got %q, want %q", tc.peer, tc.header, got, tc.want)
		}
	}
}
