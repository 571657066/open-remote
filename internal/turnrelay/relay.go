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

package turnrelay

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"github.com/pion/logging"
	"github.com/pion/turn/v4"
)

const Realm = "open-remote"

type Config struct {
	StatsListen      string
	Listen           string
	RelayBind        string
	PublicIP         net.IP
	MinPort, MaxPort uint16
	Secret           string
	TCP              bool
	// AllowLoopback is for isolated local smoke tests. Both sockets must bind to loopback.
	AllowLoopback bool
}

type Relay struct {
	*turn.Server
	Addr      net.Addr
	StatsAddr net.Addr
	stats     *http.Server
}

func NewSecret() string {
	var key [32]byte
	_, _ = rand.Read(key[:])
	return base64.RawURLEncoding.EncodeToString(key[:])
}

func Credentials(secret string, expires time.Time) (string, string) {
	var nonce [12]byte
	_, _ = rand.Read(nonce[:])
	user := strconv.FormatInt(expires.Unix(), 10) + ":" + base64.RawURLEncoding.EncodeToString(nonce[:])
	return user, password(secret, user)
}

func password(secret, username string) string {
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(username))
	return base64.StdEncoding.EncodeToString(mac.Sum(nil))
}

func authHandler(secret string) turn.AuthHandler {
	return func(username, realm string, _ net.Addr) ([]byte, bool) {
		stamp, nonce, ok := strings.Cut(username, ":")
		expiry, err := strconv.ParseInt(stamp, 10, 64)
		now := time.Now()
		if !ok || err != nil || realm != Realm || len(nonce) != 16 || expiry <= now.Unix() || expiry > now.Add(25*time.Hour).Unix() {
			return nil, false
		}
		return turn.GenerateAuthKey(username, realm, password(secret, username)), true
	}
}

var nonPublicRanges = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("192.0.0.0/24"),
	netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("198.51.100.0/24"),
	netip.MustParsePrefix("203.0.113.0/24"),
	netip.MustParsePrefix("240.0.0.0/4"),
}

func publicPeer(ip net.IP) bool {
	addr, ok := netip.AddrFromSlice(ip)
	addr = addr.Unmap()
	if !ok || !addr.Is4() || !addr.IsGlobalUnicast() || addr.IsPrivate() {
		return false
	}
	for _, prefix := range nonPublicRanges {
		if prefix.Contains(addr) {
			return false
		}
	}
	return true
}

func Open(config Config) (*Relay, error) {
	if len(config.Secret) < 32 {
		return nil, fmt.Errorf("OPENREMOTE_TURN_SECRET must contain at least 32 bytes")
	}
	if config.MinPort == 0 || config.MaxPort < config.MinPort || config.PublicIP.To4() == nil || net.ParseIP(config.RelayBind).To4() == nil {
		return nil, fmt.Errorf("TURN needs valid IPv4 addresses and a UDP allocation range")
	}
	listenIP, _, err := net.SplitHostPort(config.Listen)
	if err != nil {
		return nil, err
	}
	if config.AllowLoopback {
		if !net.ParseIP(listenIP).IsLoopback() || !net.ParseIP(config.RelayBind).IsLoopback() || !config.PublicIP.IsLoopback() {
			return nil, fmt.Errorf("local TURN tests require loopback for all addresses")
		}
	} else if !publicPeer(config.PublicIP) {
		return nil, fmt.Errorf("specify a public IPv4 address for TURN")
	}
	conn, err := net.ListenPacket("udp4", config.Listen)
	if err != nil {
		return nil, err
	}
	portRange := &turn.RelayAddressGeneratorPortRange{RelayAddress: config.PublicIP.To4(), Address: config.RelayBind, MinPort: config.MinPort, MaxPort: config.MaxPort}
	var generator turn.RelayAddressGenerator = portRange
	localIP := net.ParseIP(config.RelayBind).To4()
	if localIP.IsUnspecified() {
		localIP = net.IPv4(127, 0, 0, 1)
	}
	if !config.PublicIP.Equal(localIP) {
		generator = &localRelayGenerator{RelayAddressGeneratorPortRange: portRange, localIP: localIP, allocations: make(map[int]*localRelayConn)}
	}
	peerAllowed := func(_ net.Addr, ip net.IP) bool { return publicPeer(ip) || (config.AllowLoopback && ip.IsLoopback()) }
	var m *meter
	var events turn.EventHandler
	if config.StatsListen != "" {
		m = &meter{RelayAddressGenerator: generator, public: config.PublicIP, users: make(map[string]*counter), started: time.Now().UnixNano()}
		generator = m
		events.OnAllocationCreated = m.created
		events.OnPermissionCreated = m.permission(true)
		events.OnPermissionDeleted = m.permission(false)
		events.OnChannelCreated = m.channel(true)
		events.OnChannelDeleted = m.channel(false)
	}
	// Pion errors can include TURN usernames. Keep credential-bearing diagnostics private.
	serverConfig := turn.ServerConfig{
		LoggerFactory:     &logging.DefaultLoggerFactory{DefaultLogLevel: logging.LogLevelDisabled},
		EventHandler:      events,
		Realm:             Realm,
		AuthHandler:       authHandler(config.Secret),
		PacketConnConfigs: []turn.PacketConnConfig{{PacketConn: conn, RelayAddressGenerator: generator, PermissionHandler: peerAllowed}},
	}
	var listener net.Listener
	if config.TCP {
		listener, err = net.Listen("tcp4", conn.LocalAddr().String())
		if err != nil {
			conn.Close()
			return nil, err
		}
		serverConfig.ListenerConfigs = []turn.ListenerConfig{{Listener: listener, RelayAddressGenerator: generator, PermissionHandler: peerAllowed}}
	}
	srv, err := turn.NewServer(serverConfig)
	if err != nil {
		if listener != nil {
			listener.Close()
		}
		conn.Close()
		return nil, err
	}
	r := &Relay{Server: srv, Addr: conn.LocalAddr()}
	if m != nil {
		if err := r.startStats(config.StatsListen, config.Secret, m); err != nil {
			_ = srv.Close()
			return nil, err
		}
	}
	return r, nil
}
