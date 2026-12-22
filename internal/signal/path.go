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
	"context"
	"encoding/json"
	"io"
	"net/http"
	"time"

	"github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pepedd864/open-remote/internal/turnrelay"
)

const (
	pollInterval = 5 * time.Second
	// Require two consecutive busy windows to exclude ICE probes.
	mediaBps     = 32000
	relaySilence = 60 * time.Second
	reportTTL    = 35 * time.Second
)

type RelayStats struct {
	Context    context.Context
	URL, Token string
}
type relayWindow struct {
	prev    turnrelay.Snapshot
	at      time.Time
	day     string
	today   uint64
	in, out int64
	valid   bool
}

func (b *broker) pollRelay(cfg RelayStats) {
	client := http.Client{Timeout: 3 * time.Second, Transport: &http.Transport{}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	defer client.CloseIdleConnections()
	ticker := time.NewTicker(pollInterval)
	defer ticker.Stop()
	for {
		var snapshot turnrelay.Snapshot
		req, err := http.NewRequestWithContext(cfg.Context, "GET", cfg.URL, nil)
		if err == nil {
			req.Header.Set("Authorization", "Bearer "+cfg.Token)
			if resp, err := client.Do(req); err == nil {
				if resp.StatusCode != 200 || json.NewDecoder(io.LimitReader(resp.Body, 8<<20)).Decode(&snapshot) != nil {
					snapshot = turnrelay.Snapshot{}
				}
				resp.Body.Close()
			}
		}
		b.applyRelay(time.Now(), snapshot)
		select {
		case <-cfg.Context.Done():
			return
		case <-ticker.C:
		}
	}
}

type pathView struct {
	ConfirmedAgo int64  `json:"confirmedAgoSec,omitempty"`
	RateMissing  bool   `json:"rateMissing,omitempty"`
	Path         string `json:"path"`
	Source       string `json:"source,omitempty"`
	Up           int64  `json:"upBps"`
	Down         int64  `json:"downBps"`
	RTT          int64  `json:"rttMs,omitempty"`
}

// All fields below are protected by broker.mu. Credentials never enter pathView.
type pathState struct {
	host, viewer string
	client       proto.PathReport
	reported     time.Time
	busy         int
	// Backdate confirmed media to the start of the first busy interval.
	started, busyStart                       time.Time
	beforeDirect, beforeRelay                time.Duration
	up, down                                 int64
	relayUp, relayDown, clientUp, clientDown uint64
	observed                                 bool
	// Keepalive bytes reset silence, but do not refresh the media confirmation.
	confirmed, silentFrom time.Time
	rateMissing           bool
	since                 time.Time
	last, previous        string
	switched              bool
	direct, relay         time.Duration
}

func username(servers []ICEServer) string {
	for _, s := range servers {
		if s.Username != "" {
			return s.Username
		}
	}
	return ""
}
func (p *pathState) view(now time.Time) pathView {
	v := pathView{Path: "unknown"}
	if p.client.Path != "" && now.Sub(p.reported) <= reportTTL {
		v = pathView{Path: p.client.Path, Source: "client", Up: p.client.UpBps, Down: p.client.DownBps, RTT: p.client.RTT}
	}
	if !p.confirmed.IsZero() {
		v.Path = "relay"
		v.Source = "server"
		v.ConfirmedAgo = max(0, int64(now.Sub(p.confirmed).Seconds()))
		v.RateMissing = p.rateMissing
		v.Up, v.Down = p.up, p.down
	}
	return v
}
func (p *pathState) advance(now time.Time) {
	end := now
	if p.last != "server" {
		end = minTime(now, p.reported.Add(reportTTL))
	}
	if elapsed := end.Sub(p.since); elapsed > 0 {
		switch p.last {
		case "lan", "wan":
			p.direct += elapsed
		case "relay", "server":
			p.relay += elapsed
		}
	}
	p.since = now
	v := p.view(now)
	p.last = v.Path
	if v.Source == "server" {
		p.last = "server"
	}
	if v.Path != "unknown" {
		if p.previous != "" && p.previous != v.Path {
			p.switched = true
		}
		p.previous = v.Path
	}
}
func minTime(a, b time.Time) time.Time {
	if a.Before(b) {
		return a
	}
	return b
}
func (b *broker) report(p *pathState, r *proto.PathReport, now time.Time) {
	if p == nil || r == nil || (r.Path != "lan" && r.Path != "wan" && r.Path != "relay") || r.RTT < 0 || r.RTT > 60000 || r.UpBps < 0 || r.DownBps < 0 || r.UpBps > 100e9 || r.DownBps > 100e9 || r.UpBytes > 500e9 || r.DownBytes > 500e9 {
		return
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	// Permit one early direct transition following a relay report. It
	// consumes the exception, so repeated direct reports remain throttled.
	earlyDirect := p.client.Path == "relay" && r.Path != "relay"
	if now.Sub(p.reported) < 10*time.Second && !earlyDirect {
		return
	}
	// Account for any expired interval before extending freshness.
	p.advance(now)
	// A fresh selected direct pair overrides a previous confirmation. Any
	// future relay must independently pass both media windows again.
	if r.Path != "relay" {
		p.confirmed = time.Time{}
		p.silentFrom = time.Time{}
		p.busy = 0
	}
	p.reported = now
	p.client = *r
	p.clientUp += r.UpBytes
	p.clientDown += r.DownBytes
	p.advance(now)
}

func delta(a, b uint64) uint64             { return a - min(a, b) }
func rate(n uint64, d time.Duration) int64 { return int64(float64(n) * 8 / d.Seconds()) }
func (b *broker) applyRelay(now time.Time, s turnrelay.Snapshot) {
	b.mu.Lock()
	defer b.mu.Unlock()
	w := &b.window
	day := now.Format("2006-01-02")
	if w.day != day {
		w.today = 0
		w.day = day
	}
	d := now.Sub(w.at)
	prev := w.prev
	same := s.Users != nil && prev.Users != nil && s.Started == prev.Started && d > 0
	w.valid = same && d < 2*pollInterval
	if same {
		in, out := delta(s.Ingress, prev.Ingress), delta(s.Egress, prev.Egress)
		w.in, w.out = rate(in, d), rate(out, d)
		if w.at.Format("2006-01-02") == day {
			w.today += in + out
		}
	}
	if s.Users != nil {
		w.at = now
		w.prev = s
	}
	for _, session := range b.sessions {
		p := session.metrics
		if p == nil {
			continue
		}
		p.rateMissing = !w.valid
		if !w.valid {
			// Missing samples are neither zero bandwidth nor evidence of silence.
			p.up, p.down = 0, 0
			p.silentFrom = time.Time{}
			p.busy = 0
			p.advance(now)
			continue
		}
		h, v := s.Users[p.host], s.Users[p.viewer]
		oldH, oldV := prev.Users[p.host], prev.Users[p.viewer]
		// Reverse the viewer leg. A two-sided allocation carries the same payload twice.
		up := max(delta(h.Up, oldH.Up), delta(v.Down, oldV.Down))
		down := max(delta(h.Down, oldH.Down), delta(v.Up, oldV.Up))
		p.up, p.down = rate(up, d), rate(down, d)
		p.relayUp += up
		p.relayDown += down
		p.sampleRelay(now, d, up != 0 || down != 0)
	}
}

// Called only for intervals with two comparable TURN snapshots.
func (p *pathState) sampleRelay(now time.Time, d time.Duration, hasBytes bool) {
	if !p.confirmed.IsZero() {
		if hasBytes {
			p.silentFrom = time.Time{}
			if p.up+p.down >= mediaBps {
				p.confirmed = now
			}
		} else {
			if p.silentFrom.IsZero() {
				p.silentFrom = now.Add(-d)
			}
			deadline := p.silentFrom.Add(relaySilence)
			if !now.Before(deadline) {
				// Cut the segment at the deadline even if a poll was slightly late.
				if deadline.After(p.since) {
					p.advance(deadline)
				}
				p.confirmed = time.Time{}
				p.silentFrom = time.Time{}
				p.client = proto.PathReport{}
				p.last = "unknown"
			}
		}
		p.advance(now)
		return
	}
	if p.up+p.down < mediaBps {
		p.busy = 0
	} else {
		if p.busy == 0 {
			p.busyStart = now.Add(-d)
			if p.started.After(p.busyStart) {
				p.busyStart = p.started
			}
			if p.since.After(p.busyStart) {
				p.busyStart = p.since
			}
			p.beforeDirect, p.beforeRelay = p.direct, p.relay
		}
		p.busy++
		if p.busy == 2 {
			p.confirmed = now
			p.observed = true
		}
	}
	p.advance(now)
	if p.busy == 2 {
		p.direct = p.beforeDirect
		p.relay = p.beforeRelay + now.Sub(p.busyStart)
		p.busy = 0
	}
}

func (p *pathState) end(now time.Time) []any {
	p.advance(now)
	attrs := []any{"path", p.view(now).Path, "switched", p.switched, "directSec", int64(p.direct.Seconds()), "relaySec", int64(p.relay.Seconds())}
	if !p.reported.IsZero() {
		attrs = append(attrs, "upBytes", p.clientUp, "downBytes", p.clientDown, "byteSource", "client")
	} else if p.observed {
		attrs = append(attrs, "upBytes", p.relayUp, "downBytes", p.relayDown, "byteSource", "relay")
	}
	return attrs
}
func (b *broker) overviewPaths(now time.Time) map[string]any {
	direct, relay := 0, 0
	for _, s := range b.sessions {
		if s.metrics == nil {
			continue
		}
		switch s.metrics.view(now).Path {
		case "lan", "wan":
			direct++
		case "relay":
			relay++
		}
	}
	data := map[string]any{"direct": direct, "relay": relay}
	if w := b.window; w.valid {
		data["ingressBps"] = w.in
		data["egressBps"] = w.out
		data["todayBytes"] = w.today
	}
	return data
}
