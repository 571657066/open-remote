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

// Package mobileviewer bridges in-process mobile clients (iOS/Android) to
// internal/viewer without spawning a child process.
package mobileviewer

import (
	"context"
	"encoding/binary"
	"io"
	"net/url"
	"path/filepath"
	"strings"
	"sync"

	"github.com/pepedd864/open-remote/internal/filetransfer"
	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/lan"
	"github.com/pepedd864/open-remote/internal/terminal"
	"github.com/pepedd864/open-remote/internal/viewer"
)

// KindEnded is emitted once when the viewer session terminates.
const KindEnded byte = 0

// FrameFunc receives decoded hostio frames (Kind Video/Audio/Command) and a
// final KindEnded callback with nil data when the session finishes.
type FrameFunc func(kind byte, data []byte)

// Session owns one in-process viewer.RunWithCodecs lifecycle.
type Session struct {
	cancel context.CancelFunc
	input  *lineReader
	once   sync.Once
}

// Start launches a viewer session in the background. Commands are fed via Send;
// media and JSON events are delivered through onFrame.
func Start(origin, codecsArg string, onFrame FrameFunc) *Session {
	ctx, cancel := context.WithCancel(context.Background())
	in := newLineReader(256)
	out := &frameWriter{onFrame: onFrame}
	codecs := hostio.ParseCodecs(codecsArg)
	s := &Session{cancel: cancel, input: in}
	go func() {
		defer func() {
			in.close()
			out.finish()
		}()
		_ = viewer.RunWithCodecs(ctx, origin, isLocalOrigin(origin), codecs, in, out)
	}()
	return s
}

// StartTerminal shares the existing line-oriented mobile transport with the
// local directory. The reserved origin never opens a server connection.
func StartTerminal(origin string, onFrame FrameFunc) *Session {
	ctx, cancel := context.WithCancel(context.Background())
	in := newLineReader(256)
	out := &fileEvents{emit: onFrame}
	s := &Session{cancel: cancel, input: in}
	go func() {
		defer in.close()
		defer out.finish()
		if origin == lan.MobileOrigin {
			_ = lan.RunController(ctx, in, out)
		} else {
			_ = terminal.Run(ctx, origin, false, isLocalOrigin(origin), in, out)
		}
	}()
	return s
}

// StartFiles runs the same file client used by desktop installations, with
// access limited to a dedicated application-owned folder.
func StartFiles(origin, root string, onFrame FrameFunc) *Session {
	root, err := filepath.EvalSymlinks(root)
	if err != nil || !filepath.IsAbs(root) {
		return nil
	}
	ctx, cancel := context.WithCancel(context.Background())
	in := newLineReader(256)
	out := &fileEvents{emit: onFrame}
	s := &Session{cancel: cancel, input: in}
	go func() {
		defer in.close()
		defer out.finish()
		_ = filetransfer.RunFilesClient(ctx, filetransfer.SessionConfig{
			Origin: origin, IncludeLoopback: isLocalOrigin(origin), LocalRoot: root,
		}, in, out)
	}()
	return s
}

type fileEvents struct {
	mu    sync.Mutex
	emit  FrameFunc
	ended bool
}

func (f *fileEvents) Write(p []byte) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.ended {
		return 0, io.ErrClosedPipe
	}
	f.emit(hostio.Command, p)
	return len(p), nil
}

func (f *fileEvents) finish() {
	f.mu.Lock()
	if f.ended {
		f.mu.Unlock()
		return
	}
	f.ended = true
	emit := f.emit
	f.mu.Unlock()
	if emit != nil {
		emit(KindEnded, nil)
	}
}

// Send queues one JSON command line for the viewer. Returns false if the
// session is closed or its command buffer is full.
func (s *Session) Send(line []byte) bool {
	if s == nil || len(line) == 0 {
		return false
	}
	return s.input.push(line)
}

// Stop terminates the session cleanly. Safe to call multiple times.
func (s *Session) Stop() {
	if s == nil {
		return
	}
	s.once.Do(func() {
		s.input.close()
		s.cancel()
	})
}

func isLocalOrigin(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil {
		return false
	}
	h := strings.ToLower(u.Hostname())
	return h == "127.0.0.1" || h == "localhost" || h == "::1"
}

// lineReader is a non-blocking io.Reader backed by a buffered channel of lines.
type lineReader struct {
	mu      sync.Mutex
	closed  bool
	ch      chan []byte
	pending []byte
}

func newLineReader(capacity int) *lineReader {
	return &lineReader{ch: make(chan []byte, capacity)}
}

func (r *lineReader) push(data []byte) bool {
	buf := make([]byte, len(data), len(data)+1)
	copy(buf, data)
	if buf[len(buf)-1] != '\n' {
		buf = append(buf, '\n')
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.closed {
		return false
	}
	select {
	case r.ch <- buf:
		return true
	default:
		return false
	}
}

func (r *lineReader) close() {
	r.mu.Lock()
	if !r.closed {
		r.closed = true
		close(r.ch)
	}
	r.mu.Unlock()
}

func (r *lineReader) Read(p []byte) (int, error) {
	if len(r.pending) == 0 {
		next, ok := <-r.ch
		if !ok {
			return 0, io.EOF
		}
		r.pending = next
	}
	n := copy(p, r.pending)
	r.pending = r.pending[n:]
	return n, nil
}

// frameWriter parses hostio.Write's 5-byte framed stream and dispatches whole
// frames to onFrame without extra pipes.
type frameWriter struct {
	mu      sync.Mutex
	ended   bool
	onFrame FrameFunc
	hdr     [5]byte
	hdrLen  int
	kind    byte
	body    []byte
	bodyLen int
}

// finish keeps KindEnded last even when peer callbacks outlive the viewer.
func (w *frameWriter) finish() {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.ended {
		return
	}
	w.ended = true
	w.body = nil
	if w.onFrame != nil {
		w.onFrame(KindEnded, nil)
	}
}

func (w *frameWriter) Write(p []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.ended {
		return 0, io.ErrClosedPipe
	}

	total := len(p)
	for len(p) > 0 {
		if w.body == nil {
			need := 5 - w.hdrLen
			take := min(need, len(p))
			copy(w.hdr[w.hdrLen:], p[:take])
			w.hdrLen += take
			p = p[take:]
			if w.hdrLen < 5 {
				continue
			}
			w.kind = w.hdr[0]
			size := binary.BigEndian.Uint32(w.hdr[1:5])
			w.hdrLen = 0
			limit := hostio.FrameLimit(w.kind)
			if size == 0 || size > limit {
				return total - len(p), io.ErrShortWrite
			}
			w.body = make([]byte, size)
			w.bodyLen = 0
		}
		need := len(w.body) - w.bodyLen
		take := min(need, len(p))
		copy(w.body[w.bodyLen:], p[:take])
		w.bodyLen += take
		p = p[take:]
		if w.bodyLen == len(w.body) {
			kind, payload := w.kind, w.body
			w.body = nil
			w.bodyLen = 0
			if w.onFrame != nil {
				w.onFrame(kind, payload)
			}
		}
	}
	return total, nil
}
