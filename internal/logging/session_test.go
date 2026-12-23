// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package logging

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestCaptureMirror(t *testing.T) {
	l := &RingLogger{queue: make(chan record, 8)}
	old := current.Swap(l)
	defer current.Store(old)
	now := time.Now()
	s := NewSession(now)
	for _, v := range []string{"WGC · secret", "WGC", "token"} {
		s.Capture(now, v)
	}
	s.Capture(now.Add(time.Second), "DXGI · SYSTEM")
	if len(l.queue) != 2 {
		t.Fatal(len(l.queue))
	}
	a, b := <-l.queue, <-l.queue
	if a.event != "capture_change" || a.fields["source"] != "wgc" || b.fields["source"] != "dxgi" || b.fields["fallbackMs"] != int64(1000) {
		t.Fatal(a, b)
	}
}

func TestHostSummaryAndRoutePrivacy(t *testing.T) {
	now := time.Now()
	l := &RingLogger{dir: t.TempDir(), role: "agent", start: now, queue: make(chan record, 512), flush: make(chan chan struct{}), limit: 4 << 20}
	old := current.Swap(l)
	defer current.Store(old)
	go l.run()
	s := NewSession(now)
	s.Route(now, "host", "srflx", "UDP", "192.0.2.33", "")
	s.Route(now, "host", "srflx", "udp", "192.0.2.33", "")
	s.Route(now.Add(time.Second), "relay", "relay", "tcp", "2001:db8::5", "ice_restart")
	for i := 1; i <= 20; i++ {
		s.Sample(i, 15)
	}
	s.End(now.Add(time.Minute), Totals{Frames: 3600, Bytes: 60000000, Over50: 7, Over100: 3, Width: 1920, Height: 1080, Codec: "h264", Encoder: "nvenc-sdk", Reason: "remote_close"})
	s.End(now, Totals{})
	s = NewSession(now)
	s.Route(now, "token", "secret", "SDP", "bad", "command")
	s.End(now, Totals{Codec: "my/file", Encoder: "password", Reason: "secret"})
	Flush()
	paths, _ := filepath.Glob(filepath.Join(l.dir, "*.jsonl"))
	if len(paths) != 1 {
		t.Fatal(paths)
	}
	data, err := os.ReadFile(paths[0])
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"192.0", "2001:", "token", "secret", "SDP", "command", "my/file", "password"} {
		if bytes.Contains(data, []byte(bad)) {
			t.Fatalf("unsafe: %s", bad)
		}
	}
	lines := bytes.Split(bytes.TrimSpace(data), []byte("\n"))
	if len(lines) != 5 {
		t.Fatal(string(data))
	}
	var rows []map[string]any
	for _, line := range lines {
		var row struct {
			KV map[string]any `json:"kv"`
		}
		if len(line) > 512 || json.Unmarshal(line, &row) != nil {
			t.Fatal(string(line))
		}
		rows = append(rows, row.KV)
	}
	if rows[0]["family"] != "v4" || rows[1]["family"] != "v6" || rows[1]["atMs"] != float64(1000) {
		t.Fatal(rows)
	}
	for k, want := range map[string]any{"role": "host", "durationMs": 60000, "fps100": 6000, "send50m100": 700, "send100m100": 300, "kbps": 8000, "lossBp": 150, "rtt50": 10, "rtt95": 19, "w": 1920, "h": 1080, "codec": "h264", "encoder": "nvenc-sdk", "why": "remote_close"} {
		if n, ok := want.(int); ok {
			want = float64(n)
		}
		if rows[2][k] != want {
			t.Errorf("%s got %v want %v", k, rows[2][k], want)
		}
	}
}
