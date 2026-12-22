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

// Package logging accepts only lifecycle events, never protocol payloads.
package logging

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"sync"
	"sync/atomic"
	"time"
)

var current atomic.Pointer[RingLogger]
var once sync.Once

type RingLogger struct {
	dir, role string
	start     time.Time
	queue     chan record
	flush     chan chan struct{}
	dropped   atomic.Uint64
	limit     int64
}

func Start(dir, role string) {
	if dir == "" {
		return
	}
	switch role {
	case "viewer", "host", "agent", "mobile", "files-client", "files-host", "terminal-client", "terminal-host", "service":
	default:
		return
	}
	once.Do(func() {
		if os.MkdirAll(dir, 0700) != nil {
			return
		}
		debug.SetTraceback("all")
		path := filepath.Join(dir, "crash-go-"+time.Now().UTC().Format("20060102")+".log")
		rotate(path, 0, 2<<20)
		if f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600); err == nil {
			_ = debug.SetCrashOutput(f, debug.CrashOptions{})
			f.Close()
		}
		l := &RingLogger{dir: dir, role: role, start: time.Now(), queue: make(chan record, 512), flush: make(chan chan struct{}), limit: 4 << 20}
		if role == "mobile" {
			l.limit = 2 << 20
		}
		current.Store(l)
		go l.run()
		Event("start")
	})
}

func Event(kind string) {
	switch kind {
	case "start", "ended", "error", "panic", "accepted", "waiting", "connected", "recovering", "codec-error", "display-error", "bitrate-error", "video-size", "end-session", "file-error", "display-mode-set", "prepare-video",
		"terminal-dial", "terminal-join-sent", "terminal-waiting", "terminal-request", "terminal-approved", "terminal-denied",
		"terminal-accepted", "terminal-offer-sent", "terminal-offer-received", "terminal-answer-sent", "terminal-answer-received",
		"terminal-ice-checking", "terminal-ice-connected", "terminal-ice-failed", "terminal-ice-disconnected", "terminal-channel-open", "terminal-setup-failed",
		"terminal-remote-set", "terminal-answer-created", "terminal-gather-done", "terminal-gather-timeout", "terminal-stall",
		"files-accepted", "files-offer-received", "files-remote-set", "files-answer-created", "files-gather-done", "files-gather-timeout", "files-answer-sent", "files-connected", "files-failed", "files-stall":
	default:
		return
	}
	enqueue(record{event: kind})
}

// DumpStacks writes every goroutine's stack to this process's local crash
// file when a setup step stalls, so an exported bundle shows where it waits.
// Exports keep only frame markers (function, file base name and line).
func DumpStacks(reason string) {
	l := current.Load()
	if l == nil {
		return
	}
	buf := make([]byte, 1<<20)
	n := runtime.Stack(buf, true)
	path := filepath.Join(l.dir, "crash-go-"+time.Now().UTC().Format("20060102")+".log")
	rotate(path, int64(n), 2<<20)
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return
	}
	defer f.Close()
	fmt.Fprintf(f, "[stall %s role=%s at=%s]\n", reason, l.role, time.Now().UTC().Format(time.RFC3339))
	_, _ = f.Write(buf[:n])
	_, _ = f.Write([]byte("\n"))
}

// Flush is only for process shutdown. A broken disk must not hang exit.
func Flush() {
	if l := current.Load(); l != nil {
		done := make(chan struct{})
		timer := time.NewTimer(time.Second)
		defer timer.Stop()
		select {
		case l.flush <- done:
		case <-timer.C:
			return
		}
		select {
		case <-done:
		case <-timer.C:
		}
	}
}

func rotate(path string, n, limit int64) {
	if info, err := os.Stat(path); err == nil && info.Size()+n >= limit {
		ext := filepath.Ext(path)
		_ = os.Rename(path, path[:len(path)-len(ext)]+".1"+ext)
	}
}

func (l *RingLogger) run() {
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	var buf bytes.Buffer
	count := 0
	add := func(item record) {
		ev := item.event
		if item.sid == "" {
			item.sid = "-"
		}
		if item.fields == nil {
			item.fields = map[string]any{}
		}
		if dropped := l.dropped.Swap(0); dropped != 0 {
			item.fields["dropped"] = dropped
		}

		level := "INFO"
		if ev == "panic" || ev == "error" || ev == "codec-error" || ev == "display-error" || ev == "file-error" || ev == "bitrate-error" {
			level = "ERROR"
		}
		now := time.Now()
		_ = json.NewEncoder(&buf).Encode(map[string]any{"ts": now.UTC().Format("2006-01-02T15:04:05.000Z"), "monoMs": now.Sub(l.start).Milliseconds(), "pid": os.Getpid(), "sid": item.sid, "proc": "go-" + l.role, "mod": "helper", "lvl": level, "ev": ev, "kv": item.fields})
		count++
	}
	write := func() {
		if count == 0 {
			return
		}
		name := fmt.Sprintf("helper-%s-%d-%s.jsonl", l.role, os.Getpid(), time.Now().UTC().Format("20060102"))
		path := filepath.Join(l.dir, name)
		rotate(path, int64(buf.Len()), l.limit)
		f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
		if err == nil {
			_, err = f.Write(buf.Bytes())
			f.Close()
		}
		if err != nil {
			l.dropped.Add(uint64(count))
		}
		count = 0
		buf.Reset()
	}
	for {
		select {
		case ev := <-l.queue:
			add(ev)
			if count >= 32 || ev.event == "error" || ev.event == "panic" || ev.event == "session_summary" {
				write()
			}
		case <-tick.C:
			write()
		case done := <-l.flush:
			for n := len(l.queue); n > 0; n-- {
				add(<-l.queue)
				if count >= 32 {
					write()
				}
			}
			write()
			close(done)
		}
	}
}
