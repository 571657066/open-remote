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
	"context"
	"errors"
	"net"
	"runtime"
	"strings"
	"time"

	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

// A filter makes Pion bind a separate STUN and UDP TURN socket to each
// eligible address. Do not start transactions on virtual or scoped paths.
func usableInterface(name string) bool {
	n := strings.ToLower(name)
	for _, prefix := range []string{"awdl", "llw", "utun", "tun", "tap", "anpi", "vmenet", "vmnet", "vboxnet", "bridge", "br-", "cni", "podman", "docker", "veth", "virbr", "gif", "stf", "ipsec", "wg", "vnic", "zt", "tailscale", "vethernet", "virtualbox", "vmware"} {
		if strings.HasPrefix(n, prefix) {
			return false
		}
	}
	if strings.HasPrefix(n, "ap") && len(n) > 2 && n[2] >= '0' && n[2] <= '9' {
		return false
	}
	iface, err := net.InterfaceByName(name)
	// Android's network provider may not expose net.Interface.
	if err != nil {
		return runtime.GOOS == "android"
	}
	return iface.Flags&net.FlagUp != 0 && iface.Flags&net.FlagRunning != 0 && (runtime.GOOS == "android" || iface.Flags&net.FlagPointToPoint == 0)
}
func usableIP(ip net.IP) bool { return ip.IsLoopback() || ip.IsGlobalUnicast() }

// LimitPaths applies the remote-desktop interface and IP filters and the
// short STUN gather timeout to side channels (terminal, file transfer) that
// wait for complete gathering before answering.
func LimitPaths(se *webrtc.SettingEngine) { filterPaths(se) }

func filterPaths(se *webrtc.SettingEngine) {
	se.SetInterfaceFilter(routedInterfaces())
	se.SetIPFilter(usableIP)
	se.SetSTUNGatherTimeout(900 * time.Millisecond)
}

// InitialICE is owned by the SDP exchange, then drained by the existing
// session loop. Pion callbacks must never block on a WebSocket or write SDP.
// An ICE restart replaces the callback and retires all generation-zero data.
type InitialICE struct {
	candidates chan string
	ready      chan struct{}
	sentSDP    string
}

func (i *InitialICE) Arm(pc *webrtc.PeerConnection, observe func(*webrtc.ICECandidate)) {
	i.candidates = make(chan string, 64)
	i.ready = make(chan struct{}, 1)
	ready, q := i.ready, i.candidates
	pc.OnICECandidate(func(c *webrtc.ICECandidate) {
		if observe != nil {
			observe(c)
		}
		if c != nil {
			select {
			case q <- c.ToJSON().Candidate:
			default:
			}
		}
		select {
		case ready <- struct{}{}:
		default:
		}
	})
}
func (i *InitialICE) Local(ctx context.Context, pc *webrtc.PeerConnection, d webrtc.SessionDescription) error {
	if i.ready == nil {
		return Gather(ctx, pc, d, 8*time.Second)
	}
	if err := pc.SetLocalDescription(d); err != nil {
		return err
	}
	// The candidate pool or a fast STUN response can beat the host
	// callback. A host missing from the SDP can turn an early LAN check
	// into a peer-reflexive pair. Coalesce only that case, never wait for
	// a second address family or for STUN/TURN to finish.
	deadline := time.Now().Add(150 * time.Millisecond)
	relayOnly := pc.GetConfiguration().ICETransportPolicy == webrtc.ICETransportPolicyRelay
	for pc.ICEGatheringState() != webrtc.ICEGatheringStateComplete {
		sdp := pc.LocalDescription().SDP
		if strings.Contains(sdp, "a=candidate:") {
			if relayOnly || strings.Contains(sdp, " typ host") {
				break
			}
			if grace := time.Now().Add(20 * time.Millisecond); grace.Before(deadline) {
				deadline = grace
			}
		}
		left := time.Until(deadline)
		if left <= 0 {
			break
		}
		select {
		case <-i.ready:
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(left):
		}
	}
	i.sentSDP = pc.LocalDescription().SDP
	return nil
}
func (i *InitialICE) Out() <-chan string { return i.candidates }
func (i *InitialICE) Retire()            { i.candidates = nil; i.sentSDP = "" }
func (r *Recovery) SendCandidate(candidate string) error {
	if r.generation != 0 || r.Initial.Out() == nil || strings.Contains(r.Initial.sentSDP, "a="+candidate+"\r\n") {
		return nil
	}
	if r.send == nil {
		return errors.New("signaling is not ready for trickle ICE")
	}
	return r.send(sigproto.Message{Kind: "candidate", Candidate: candidate})
}
func (r *Recovery) AddCandidate(pc *webrtc.PeerConnection, msg sigproto.Message) error {
	if r.generation != 0 || r.Initial.Out() == nil {
		return nil
	}
	if msg.Generation != 0 || !strings.HasPrefix(msg.Candidate, "candidate:") {
		return errors.New("invalid initial ICE candidate")
	}
	return pc.AddICECandidate(webrtc.ICECandidateInit{Candidate: msg.Candidate})
}
