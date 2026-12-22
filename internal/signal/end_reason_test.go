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
