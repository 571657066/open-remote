// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"context"
	"errors"
	"testing"

	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

func TestDirectOnlyFailureIsNamed(t *testing.T) {
	stun := sigproto.ICEServer{URLs: []string{"stun:example.test:3478"}}
	turn := sigproto.ICEServer{URLs: []string{"turn:example.test:3478?transport=udp"}}
	for _, test := range []struct {
		name      string
		accepted  sigproto.Message
		connected bool
		want      bool
	}{
		{"no relay", sigproto.Message{ICEServers: []sigproto.ICEServer{stun}}, false, true},
		{"relay offered", sigproto.Message{ICEServers: []sigproto.ICEServer{stun, turn}}, false, false},
		{"lan", sigproto.Message{LAN: true}, false, false},
		{"was connected", sigproto.Message{Mode: sigproto.ModeDisplay}, true, false},
	} {
		s := viewerSession{ctx: context.Background(), accepted: test.accepted, startupConnected: test.connected}
		done, err := s.handlePeerState(viewerPeerState{state: webrtc.PeerConnectionStateFailed})
		var e *signalingError
		got := errors.As(err, &e) && e.code == sigproto.ErrRelayDisabled
		if !done || got != test.want {
			t.Errorf("%s: done %v, error %v", test.name, done, err)
		}
	}
}
