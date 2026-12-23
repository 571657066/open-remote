// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"net/http"
	"net/netip"
	"path/filepath"
	"strings"
	"time"
)

func canonicalIP(raw string) string {
	if raw == "" {
		return ""
	}
	ip, err := netip.ParseAddr(raw)
	if err != nil {
		return ""
	}
	return ip.WithZone("").Unmap().String()
}

// Old Caddy appends the actual peer to XFF but passes X-Real-IP through.
// Keep this compatibility path out of rate limiting and explicit proxy mode.
func (b *broker) clientIP(r *http.Request) string {
	if b.config.TrustedProxy == nil {
		check, _ := r.Context().Value(legacyProxyKey{}).(func() bool)
		if values := r.Header.Values("X-Forwarded-For"); len(values) == 1 && check != nil && check() {
			raw := values[0]
			if ip := canonicalIP(strings.TrimSpace(raw[strings.LastIndexByte(raw, ',')+1:])); ip != "" {
				return ip
			}
		}
	}
	return canonicalIP(b.requestIP(r))
}

// Keep admin metadata out of Device, which is shared with all clients.
// The hidden file is ignored by old versions and by device quota counts.
type deviceSource struct {
	ConnectionIP string `json:"connectionIp,omitempty"`
	ConnectedAt  int64  `json:"connectedAt,omitempty"`
}

func (s *AccountStore) sourcePath(user, id string) string {
	return filepath.Join(s.deviceFolder(user), ".source-"+id)
}
func (s *AccountStore) recordSource(user, id, ip string) {
	if ip == "" || !deviceRule.MatchString(id) {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, e := s.boundDevice(user, id); e == nil {
		_ = atomicJSON(s.sourcePath(user, id), deviceSource{ip, time.Now().Unix()})
	}
}

type sessionSources struct {
	ViewerIP string `json:"viewerIp,omitempty"`
	HostIP   string `json:"hostIp,omitempty"`
}

func (b *broker) moveViewer(req joinRequest, ip string) {
	b.mu.Lock()
	for _, session := range b.sessions {
		if session.metrics == req.metrics {
			session.ViewerIP = ip
			break
		}
	}
	b.mu.Unlock()
	if id := req.viewerIdentity; id.Device != "" {
		b.config.Accounts.recordSource(id.User, id.Device, ip)
	}
}

func ipFilter(r *http.Request) (string, bool) {
	if r == nil {
		return "", true
	}
	raw := r.URL.Query().Get("ip")
	ip := canonicalIP(raw)
	return ip, raw == "" || ip != ""
}
