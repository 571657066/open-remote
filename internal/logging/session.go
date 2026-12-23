// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package logging

import (
	"fmt"
	"net/netip"
	"strings"
	"sync/atomic"
	"time"
)

type record struct {
	event, sid string
	fields     map[string]any
}

func enqueue(item record) {
	if l := current.Load(); l != nil {
		select {
		case l.queue <- item:
		default:
			l.dropped.Add(1)
		}
	}
}

var serial atomic.Uint32

// Each session has one owner, the host control loop. The frame writer only
// increments counters. No addresses, SDP or unfiltered strings enter the queue.
type Session struct {
	start, fallback time.Time
	capture         string
	sid             string
	last            [4]string
	rtt             map[int]int
	n, loss         int
}

func NewSession(now time.Time) *Session {
	if current.Load() == nil {
		return nil
	}
	return &Session{start: now, sid: fmt.Sprintf("s_%08x", serial.Add(1)^uint32(now.UnixNano())), rtt: map[int]int{}}
}

// Capture mirrors the native SYSTEM worker into the user agent's export.
// Never copy the descriptive suffix from the native driver.
func (s *Session) Capture(now time.Time, description string) {
	if s == nil || s.sid == "" {
		return
	}
	name, _, _ := strings.Cut(description, " ")
	source := enum(strings.ToLower(name), "dxgi", "wgc", "gdi")
	if source == "unknown" || source == s.capture {
		return
	}
	s.capture = source
	if source == "wgc" && s.fallback.IsZero() {
		s.fallback = now
	}
	var elapsed int64
	if !s.fallback.IsZero() {
		elapsed = now.Sub(s.fallback).Milliseconds()
	}
	if source == "dxgi" {
		s.fallback = time.Time{}
	}
	enqueue(record{"capture_change", s.sid, map[string]any{"source": source, "fallbackMs": elapsed}})
}

func enum(s string, allowed ...string) string {
	for _, v := range allowed {
		if s == v {
			return v
		}
	}
	return "unknown"
}

func family(address string) string {
	ip, err := netip.ParseAddr(address)
	if err != nil {
		return "unknown"
	}
	if ip.Unmap().Is4() {
		return "v4"
	}
	return "v6"
}

func (s *Session) Route(now time.Time, local, remote, proto, address string, reason string) {
	if s == nil {
		return
	}
	candidate := func(value string) string { return enum(value, "host", "srflx", "prflx", "relay") }
	route := [4]string{candidate(local), candidate(remote), enum(strings.ToLower(proto), "udp", "tcp"), family(address)}
	if s.last == route && reason == "" {
		return
	}
	if s.last[0] == "" {
		reason = "initial"
	} else if reason == "" {
		reason = "pair_change"
	}
	s.last = route
	enqueue(record{"route_change", s.sid, map[string]any{"local": route[0], "remote": route[1], "proto": route[2], "family": route[3], "atMs": now.Sub(s.start).Milliseconds(), "why": enum(reason, "initial", "pair_change", "ice_restart", "peer_switch")}})
}

func (s *Session) Sample(ms, loss int) {
	if s == nil {
		return
	}
	if ms > 0 && ms <= 60000 {
		s.rtt[ms]++
	}
	if loss >= 0 && loss <= 1000 {
		s.loss += loss
		s.n++
	}
}

type Totals struct {
	Frames, Bytes, Over50, Over100 uint64
	Width, Height                  int
	Codec, Encoder, Reason         string
}

func (s *Session) End(now time.Time, t Totals) {
	if s == nil || s.sid == "" {
		return
	}
	ms := max(1, now.Sub(s.start).Milliseconds())
	kv := map[string]any{"role": "host", "durationMs": ms, "w": min(65535, max(0, t.Width)), "h": min(65535, max(0, t.Height)),
		"codec":   enum(t.Codec, "h264", "h265", "av1", "h265-hdr", "h265-444", "rgb"),
		"encoder": enum(t.Encoder, "nvenc-sdk", "amf", "ffmpeg-amf", "ffmpeg-nvenc", "ffmpeg-qsv", "mft", "software", "videotoolbox", "mediacodec", "vaapi"),
		"why":     enum(t.Reason, "local_close", "remote_close", "signal_lost", "worker_exit", "error", "timeout", "cancelled", "setup_failed")}
	rate := func(n uint64, scale float64) int64 { return min(999999999, int64(float64(n)*scale/float64(ms)+0.5)) }
	kv["fps100"] = rate(t.Frames, 100000)
	kv["kbps"] = rate(t.Bytes, 8)
	kv["send50m100"] = rate(t.Over50, 6000000)
	kv["send100m100"] = rate(t.Over100, 6000000)
	if s.n > 0 {
		kv["lossBp"] = (s.loss*10 + s.n/2) / s.n
	}
	count := 0
	for _, v := range s.rtt {
		count += v
	}
	if count > 0 {
		cumulative := 0
		for i := 1; i <= 60000; i++ {
			cumulative += s.rtt[i]
			if cumulative*100 >= 50*count && kv["rtt50"] == nil {
				kv["rtt50"] = i
			}
			if cumulative*100 >= 95*count {
				kv["rtt95"] = i
				break
			}
		}
	}
	enqueue(record{"session_summary", s.sid, kv})
	s.sid = ""
}
