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
