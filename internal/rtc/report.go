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
	"time"

	"github.com/pepedd864/open-remote/internal/signal/proto"
	"github.com/pion/webrtc/v4"
)

// ReportPath runs only on the host, after the server advertised support.
// Stop before reusing a resident signaling connection for another session.
func ReportPath(ctx context.Context, accepted proto.Message, current func() *webrtc.PeerConnection, send func(proto.Message) error) func() {
	if !accepted.PathReports {
		return func() {}
	}
	ctx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		// The host owns this ICE callback. Never wait for stats or signaling
		// on Pion's ICE loop, and never retain a candidate in the queue.
		changed := make(chan struct{}, 1)
		wake := func(*webrtc.ICECandidatePair) {
			select {
			case changed <- struct{}{}:
			default:
			}
		}
		watch := time.NewTicker(time.Second)
		defer watch.Stop()
		var watched *webrtc.PeerConnection
		last := sample{at: time.Now()}
		retry := false
		for {
			select {
			case <-ctx.Done():
				return
			case <-changed:
				retry = true
			case <-watch.C:
			}
			pc := current()
			if pc == nil || pc.ConnectionState() != webrtc.PeerConnectionStateConnected {
				continue
			}
			if pc != watched {
				s := pc.SCTP()
				if s == nil || s.Transport() == nil || s.Transport().ICETransport() == nil {
					continue
				}
				s.Transport().ICETransport().OnSelectedCandidatePairChange(wake)
				watched = pc
				retry = true
			}
			due := last.pc == nil || time.Since(last.at) >= 15*time.Second-50*time.Millisecond
			if !due && (!retry || last.path != "relay") {
				continue
			}
			now, ok := readSample(pc)
			if !ok {
				continue
			}
			retry = false
			if !due && now.path == "relay" {
				continue
			}
			r := now.report(last)
			last = now
			if ctx.Err() != nil || send(proto.Message{Kind: "path-report", PathReport: &r}) != nil {
				return
			}
		}
	}()
	return func() { cancel(); <-done }
}

type sample struct {
	at       time.Time
	path     string
	pc       *webrtc.PeerConnection
	up, down uint64
	rtt      int64
}

func readSample(pc *webrtc.PeerConnection) (sample, bool) {
	s := pc.SCTP()
	if s == nil || s.Transport() == nil || s.Transport().ICETransport() == nil {
		return sample{}, false
	}
	ice := s.Transport().ICETransport()
	pair, e := ice.GetSelectedCandidatePair()
	if e != nil || pair == nil || pair.Remote == nil || pair.Local == nil {
		return sample{}, false
	}
	stats, ok := ice.GetSelectedCandidatePairStats()
	if !ok {
		return sample{}, false
	}
	path := "wan"
	if pair.Local.Typ == webrtc.ICECandidateTypeRelay || pair.Remote.Typ == webrtc.ICECandidateTypeRelay {
		path = "relay"
	} else if ip := net.ParseIP(pair.Remote.Address); ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast() {
		path = "lan"
	}
	totals := ice.Stats()
	var rtt int64
	if stats.CurrentRoundTripTime > 0 {
		rtt = max(1, int64(stats.CurrentRoundTripTime*1000+.5))
	}
	return sample{time.Now(), path, pc, totals.BytesSent, totals.BytesReceived, rtt}, true
}
func (s sample) report(prev sample) proto.PathReport {
	up, down := s.up, s.down
	if prev.pc == s.pc && up >= prev.up && down >= prev.down {
		up -= prev.up
		down -= prev.down
	}
	seconds := s.at.Sub(prev.at).Seconds()
	return proto.PathReport{Path: s.path, UpBps: int64(float64(up) * 8 / seconds), DownBps: int64(float64(down) * 8 / seconds), RTT: s.rtt, UpBytes: up, DownBytes: down}
}
