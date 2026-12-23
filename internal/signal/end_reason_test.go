// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"strings"
	"testing"

	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

func TestEndReason(t *testing.T) {
	long := strings.Repeat("错", 300)
	for _, c := range []struct{ in, want Message }{
		{Message{Kind: "end"}, Message{Kind: "end"}},
		{Message{Kind: "end", ErrorCode: sigproto.ErrHostClosed}, Message{Kind: "end", ErrorCode: sigproto.ErrHostClosed}},
		{Message{Kind: "end", ErrorCode: sigproto.ErrHostFailed, Error: long, SDP: "x"},
			Message{Kind: "end", ErrorCode: sigproto.ErrHostFailed, Error: long[:200*len("错")]}},
		// Only the server may claim these.
		{Message{Kind: "end", ErrorCode: sigproto.ErrTakenOver, Error: "x"}, Message{Kind: "end"}},
	} {
		got := sigproto.EndReason(c.in)
		if got.Kind != c.want.Kind || got.ErrorCode != c.want.ErrorCode || got.Error != c.want.Error || got.SDP != "" {
			t.Fatalf("%+v: got %+v", c.in, got)
		}
	}
}
