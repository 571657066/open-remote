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
	"net"
	"strings"
	"time"

	"github.com/pepedd864/open-remote/internal/appenv"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/ice/v4"
	"github.com/pion/webrtc/v4"
)

// ConfigureSettings applies the shared ICE timeout, loopback, and SCTP sizing
// configuration to a WebRTC SettingEngine.
func ConfigureSettings(settings *webrtc.SettingEngine, includeLoopback, loopbackOnly bool, sctpMaxMessage uint32) {
	settings.SetIncludeLoopbackCandidate(includeLoopback || loopbackOnly)
	settings.SetICETimeouts(3*time.Second, 8*time.Second, time.Second)
	settings.SetSCTPMaxMessageSize(sctpMaxMessage)
	if loopbackOnly {
		RestrictToLoopback(settings)
	}
}

// ConfigureNomination keeps direct candidates preferred, but avoids the
// default two-second relay hold once both sides have completed gathering.
// Negotiated trickle limits gathering to usable paths without changing policy.
func ConfigureNomination(se *webrtc.SettingEngine, msg sigproto.Message, account bool) {
	if msg.Trickle && account && msg.ICERestart {
		initialNetwork(se, !msg.RelayOnly && len(msg.ICEServers) > 0)
	}
	if msg.Trickle && !msg.Handoff {
		filterPaths(se)
	}
	if account && msg.ICERestart {
		// Recover a lost initial handshake flight without waiting a full second.
		se.SetDTLSRetransmissionInterval(250 * time.Millisecond)
	}
	if msg.RelayOnly {
		se.SetRelayAcceptanceMinWait(0)
	} else if account && msg.ICERestart {
		// Nominate working direct pairs before TURN. Pion otherwise holds
		// server/peer reflexive candidates for 500/1000 ms.
		se.SetSrflxAcceptanceMinWait(100 * time.Millisecond)
		se.SetPrflxAcceptanceMinWait(150 * time.Millisecond)
		se.SetRelayAcceptanceMinWait(400 * time.Millisecond)
	}
}

// RestrictToLoopback is reserved for isolated synthetic fixtures. Unlike
// merely adding loopback candidates, it excludes physical interfaces and
// multicast DNS so a test never probes a user's LAN.
func RestrictToLoopback(settings *webrtc.SettingEngine) {
	settings.SetIncludeLoopbackCandidate(true)
	settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	settings.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	settings.SetInterfaceFilter(func(name string) bool {
		iface, err := net.InterfaceByName(name)
		return err == nil && iface.Flags&net.FlagLoopback != 0
	})
	// A loopback interface can carry non-loopback aliases (for example a
	// local VM gateway), so interface filtering alone is insufficient.
	settings.SetIPFilter(func(ip net.IP) bool { return ip.To4() != nil && ip.IsLoopback() })
}

// PeerConfig translates a signaling message's ICE servers and relay policy
// into a Pion WebRTC configuration.
//
// OPENREMOTE_RELAY_TRANSPORT=tcp|udp keeps only TURN URLs of that transport
// (STUN is untouched). TCP can be faster on networks that throttle UDP.
// If filtering would remove all TURN URLs, keep the offered set unchanged.
func PeerConfig(msg sigproto.Message) webrtc.Configuration {
	if msg.LAN {
		return webrtc.Configuration{}
	}
	return peerConfig(msg, strings.ToLower(strings.TrimSpace(appenv.Get("RELAY_TRANSPORT"))))
}

// RestrictLAN binds media to the address of the authenticated signaling socket.
func RestrictLAN(se *webrtc.SettingEngine, msg sigproto.Message) {
	if !msg.LAN {
		return
	}
	own := net.ParseIP(msg.LANIP)
	se.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	se.SetIncludeLoopbackCandidate(own.IsLoopback())
	se.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	se.SetIPFilter(func(ip net.IP) bool { return own != nil && ip.Equal(own) })
}

func peerConfig(msg sigproto.Message, relayTransport string) webrtc.Configuration {
	var config webrtc.Configuration
	servers := filterRelayTransport(msg.ICEServers, relayTransport)
	for _, srv := range servers {
		config.ICEServers = append(config.ICEServers, webrtc.ICEServer{
			URLs:       srv.URLs,
			Username:   srv.Username,
			Credential: srv.Credential,
		})
	}
	if msg.RelayOnly {
		config.ICETransportPolicy = webrtc.ICETransportPolicyRelay
	}
	return config
}

// Gather installs the local description and waits until ICE gathering finishes
// or timeout/ctx expires.
func Gather(ctx context.Context, pc *webrtc.PeerConnection, description webrtc.SessionDescription, timeout time.Duration) error {
	finished := webrtc.GatheringCompletePromise(pc)
	if err := pc.SetLocalDescription(description); err != nil {
		return err
	}
	waitCtx := ctx
	var cancel context.CancelFunc
	if timeout > 0 {
		waitCtx, cancel = context.WithTimeout(ctx, timeout)
		defer cancel()
	}
	select {
	case <-finished:
	case <-waitCtx.Done():
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if pc.LocalDescription() == nil {
			return waitCtx.Err()
		}
	}
	return nil
}

// turnTransport reports "udp" or "tcp" for a TURN URL and "" for anything else.
// turns: is TLS over TCP; plain turn: without a transport defaults to UDP.
func turnTransport(raw string) string {
	lower := strings.ToLower(raw)
	switch {
	case strings.HasPrefix(lower, "turns:"):
		return "tcp"
	case !strings.HasPrefix(lower, "turn:"):
		return ""
	case strings.Contains(lower, "transport=tcp"):
		return "tcp"
	default:
		return "udp"
	}
}

func filterRelayTransport(servers []sigproto.ICEServer, want string) []sigproto.ICEServer {
	if want != "tcp" && want != "udp" {
		return servers
	}
	var out []sigproto.ICEServer
	kept := false
	for _, srv := range servers {
		var urls []string
		for _, u := range srv.URLs {
			switch turnTransport(u) {
			case "":
				urls = append(urls, u)
			case want:
				urls = append(urls, u)
				kept = true
			}
		}
		if len(urls) > 0 {
			srv.URLs = urls
			out = append(out, srv)
		}
	}
	if !kept {
		return servers
	}
	return out
}
