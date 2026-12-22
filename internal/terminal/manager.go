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

// Package terminal owns local PTYs independently of their WebRTC attachments.
package terminal

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

const (
	retention    = 7 * 24 * time.Hour
	maxSessions  = 8
	historyLimit = 2 << 20
	block        = 16 << 10
)

type console interface {
	io.ReadWriteCloser
	Resize(int, int) error
}
type record struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Created int64  `json:"created"`
	Expires int64  `json:"expires"`
	Ended   bool   `json:"ended"`
	Cols    int    `json:"cols"`
	Rows    int    `json:"rows"`
}
type disk struct {
	record
	Widths      []uint32 `json:"widths,omitempty"`
	ShellWidths []uint32 `json:"shellWidths,omitempty"`
	History     []byte   `json:"history"`
	End         int64    `json:"end"`
}
type session struct {
	changed chan struct{}
	disk
	proc            console
	screen          *termScreen
	viewers         map[string]bool
	writer, pending string
	dirty           bool
}
type audit struct {
	At             int64
	Source, Action string
}
type manager struct {
	mu         sync.Mutex
	dir        string
	sessions   map[string]*session
	now        func() time.Time
	start      func(int, int) (console, error)
	log        []audit
	auditDirty bool
	closed     bool
}
type command struct {
	Wait     bool   `json:"wait,omitempty"`
	Snapshot bool   `json:"snapshot,omitempty"`
	Kind     string `json:"kind"`
	ID       string `json:"id"`
	Name     string `json:"name"`
	Data     []byte `json:"data"`
	Offset   int64  `json:"offset"`
	Cols     int    `json:"cols"`
	Rows     int    `json:"rows"`
}
type reply struct {
	wake        <-chan struct{}
	Follow      bool     `json:"follow,omitempty"`
	Snapshot    bool     `json:"snapshot,omitempty"`
	Widths      []uint32 `json:"widths,omitempty"`
	ShellWidths []uint32 `json:"shellWidths,omitempty"`
	Kind        string   `json:"kind"`
	Error       string   `json:"error,omitempty"`
	Items       []record `json:"items,omitempty"`
	ID          string   `json:"id,omitempty"`
	Data        []byte   `json:"data,omitempty"`
	Offset      int64    `json:"offset"`
	End         int64    `json:"end"`
	Reset       bool     `json:"reset,omitempty"`
	Writer      bool     `json:"writer"`
	Pending     bool     `json:"pending"`
	Ended       bool     `json:"ended"`
	Cols        int      `json:"cols,omitempty"`
	Rows        int      `json:"rows,omitempty"`
}

func uid() string { var b [16]byte; rand.Read(b[:]); return hex.EncodeToString(b[:]) }
func newManager(dir string, now func() time.Time) (*manager, error) {
	if err := privateDirectory(dir); err != nil {
		return nil, err
	}
	m := &manager{dir: dir, now: now, start: openConsole, sessions: map[string]*session{}}
	files, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	for _, f := range files {
		if !f.Type().IsRegular() {
			continue
		}
		name := f.Name()
		if strings.HasPrefix(name, ".saving-") {
			if err := os.Remove(filepath.Join(dir, name)); err != nil {
				return nil, err
			}
			continue
		}
		if !strings.HasSuffix(name, ".json") {
			continue
		}
		b, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return nil, err
		}
		if name == "audit.json" {
			if err = json.Unmarshal(b, &m.log); err != nil {
				return nil, err
			}
			continue
		}
		var d disk
		if err = json.Unmarshal(b, &d); err != nil {
			return nil, err
		}
		if _, err = hex.DecodeString(d.ID); err != nil || len(d.ID) != 32 || name != d.ID+".json" || d.End < int64(len(d.History)) || len(d.History) > historyLimit {
			return nil, errors.New("终端历史无效")
		}
		d.Ended = true
		if d.Expires == 0 {
			info, e := f.Info()
			if e != nil {
				return nil, e
			}
			d.Expires = info.ModTime().Add(retention).Unix()
		}
		m.sessions[d.ID] = &session{disk: d, viewers: map[string]bool{}, dirty: true}
	}
	return m, m.flush()
}
func (m *manager) save(name string, x any) error {
	f, err := os.CreateTemp(m.dir, ".saving-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	err = json.NewEncoder(f).Encode(x)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), filepath.Join(m.dir, name+".json"))
}
func (m *manager) audit(src, action string) {
	m.auditDirty = true
	m.log = append(m.log, audit{m.now().Unix(), src, action})
}

// A shared edge per session wakes every attached reader. Both registration
// and publication run under m.mu so an echo can never fall between them.
func (s *session) notify() {
	if s.changed != nil {
		close(s.changed)
		s.changed = nil
	}
}

func (m *manager) end(s *session) {
	s.notify()
	if s.proc != nil {
		p := s.proc
		s.proc = nil
		go p.Close()
	}
	s.Ended = true
	s.screen = nil
	s.writer = ""
	s.pending = ""
	if s.Expires == 0 {
		s.Expires = m.now().Add(retention).Unix()
	}
	s.dirty = true
}
func (m *manager) flush() error {
	now := m.now().Unix()
	for id, s := range m.sessions {
		if s.Expires > 0 && now >= s.Expires {
			m.end(s)
			if err := os.Remove(filepath.Join(m.dir, id+".json")); err != nil && !os.IsNotExist(err) {
				return err
			}
			delete(m.sessions, id)
			m.audit("local", "expire")
			continue
		}
		if s.dirty {
			if err := m.save(id, s.disk); err != nil {
				return err
			}
			s.dirty = false
		}
	}
	n := 0
	for _, a := range m.log {
		if a.At > now-30*86400 {
			m.log[n] = a
			n++
		}
	}
	if !m.auditDirty && n == len(m.log) && m.log != nil {
		return nil
	}
	m.log = m.log[:n]
	if m.log == nil {
		m.log = []audit{}
	}
	if e := m.save("audit", m.log); e != nil {
		return e
	}
	m.auditDirty = false
	return nil
}
func (m *manager) close() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.closed = true
	for _, s := range m.sessions {
		m.end(s)
	}
	return m.flush()
}
func (m *manager) read(s *session, p console) {
	buf := make([]byte, 32<<10)
	for {
		n, err := p.Read(buf)
		m.mu.Lock()
		if s.proc != p {
			m.mu.Unlock()
			return
		}
		if n > 0 {
			s.History = append(s.History, buf[:n]...)
			s.End += int64(n)
			if s.screen != nil {
				s.screen.Write(buf[:n])
			}
			s.notify()
			if len(s.History) > historyLimit {
				s.History = s.History[len(s.History)-historyLimit:]
			}
			s.dirty = true
		}
		if err != nil {
			m.end(s)
			m.mu.Unlock()
			return
		}
		m.mu.Unlock()
	}
}
func (m *manager) detach(peer string) {
	for _, s := range m.sessions {
		if !s.viewers[peer] {
			continue
		}
		delete(s.viewers, peer)
		if s.writer == peer {
			s.writer = ""
			s.pending = ""
		}
		if s.pending == peer {
			s.pending = ""
		}
		if len(s.viewers) == 0 && s.Expires == 0 {
			s.Expires = m.now().Add(retention).Unix()
			s.dirty = true
		}
	}
}
func fail(msg string) reply { return reply{Kind: "error", Error: msg} }
func size(c command) bool   { return c.Cols >= 2 && c.Cols <= 1000 && c.Rows >= 1 && c.Rows <= 500 }
func (m *manager) handle(peer, src string, c command) reply {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.closed || peer == "" || src == "" {
		return fail("未授权")
	}
	s := m.sessions[c.ID]
	switch c.Kind {
	case "list":
		r := reply{Kind: "list"}
		for _, v := range m.sessions {
			if v.Expires == 0 || v.Expires > m.now().Unix() {
				r.Items = append(r.Items, v.record)
			}
		}
		sort.Slice(r.Items, func(i, j int) bool { return r.Items[i].Created > r.Items[j].Created })
		return r
	case "detach":
		m.detach(peer)
		return reply{Kind: "detached"}
	case "create":
		if len(m.sessions) >= maxSessions {
			return fail("已达 8 个会话，请先删除已结束的会话")
		}
		if !size(c) {
			return fail("无效终端尺寸")
		}
		p, err := m.start(c.Cols, c.Rows)
		if err != nil {
			return fail("无法启动终端：" + err.Error())
		}
		s = &session{disk: disk{Widths: hostWidths(), ShellWidths: shellWidthOverrides(), record: record{ID: uid(), Name: fmt.Sprintf("终端 %d", len(m.sessions)+1), Created: m.now().Unix(), Cols: c.Cols, Rows: c.Rows}}, proc: p, screen: newTermScreen(c.Cols, c.Rows), viewers: map[string]bool{}, dirty: true}
		if err = m.save(s.ID, s.disk); err != nil {
			p.Close()
			return fail("无法保存会话")
		}
		m.sessions[s.ID] = s
		go m.read(s, p)
	default:
		if s == nil || s.Expires > 0 && s.Expires <= m.now().Unix() {
			return fail("会话不存在或已过期")
		}
	}
	switch c.Kind {
	case "create", "attach":
		m.detach(peer)
		s.viewers[peer] = true
		if !s.Ended {
			s.Expires = 0
			if s.writer == "" {
				s.writer = peer
			}
			s.dirty = true
		}
	case "rename":
		name := strings.TrimSpace(c.Name)
		if name == "" || utf8.RuneCountInString(name) > 40 || strings.ContainsAny(name, "\x00\r\n") {
			return fail("名称需为 1 至 40 个字符")
		}
		s.Name = name
		s.dirty = true
	case "delete":
		if !s.Ended {
			return fail("请先终止会话")
		}
		if err := os.Remove(filepath.Join(m.dir, s.ID+".json")); err != nil && !os.IsNotExist(err) {
			return fail("删除失败")
		}
		delete(m.sessions, s.ID)
	case "terminate":
		if s.writer != "" && s.writer != peer {
			return fail("请先接管")
		}
		m.end(s)
	default:
		if !s.viewers[peer] {
			return fail("尚未打开会话")
		}
		switch c.Kind {
		case "take":
			if s.Ended {
				return fail("已结束")
			}
			if s.writer == "" {
				s.writer = peer
			} else if peer != s.writer {
				if s.pending != "" && s.pending != peer {
					return fail("已有待确认的接管请求")
				}
				s.pending = peer
			}
		case "allow", "deny":
			if peer != s.writer || s.pending == "" {
				return fail("请求已失效")
			}
			if c.Kind == "allow" {
				s.writer = s.pending
			}
			s.pending = ""
		case "input", "resize":
			if peer != s.writer || s.proc == nil {
				return fail("当前为只读")
			}
			if c.Kind == "resize" {
				if !size(c) || s.proc.Resize(c.Cols, c.Rows) != nil {
					return fail("尺寸更新失败")
				}
				s.Cols, s.Rows = c.Cols, c.Rows
				if s.screen != nil {
					s.screen.Resize(c.Cols, c.Rows)
				}
				s.dirty = true
			} else {
				if len(c.Data) > block {
					return fail("输入过长")
				}
				// Never hold the manager lock over blocking PTY writes.
				p := s.proc
				m.mu.Unlock()
				_, err := p.Write(c.Data)
				m.mu.Lock()
				if err != nil {
					return fail("输入失败")
				}
			}
			return reply{}
		case "pull":
			r := reply{Kind: "output", Follow: true, ID: s.ID, End: s.End, Writer: peer == s.writer, Ended: s.Ended, Pending: peer == s.writer && s.pending != "", Cols: s.Cols, Rows: s.Rows}
			if c.Snapshot && !s.Ended && s.screen != nil {
				r.Snapshot = true
				r.Data = s.screen.Snapshot()
				r.Offset = s.End
				return r
			}
			if c.Wait && c.Offset == s.End && !s.Ended {
				if s.changed == nil {
					s.changed = make(chan struct{})
				}
				r.wake = s.changed
				return r
			}
			first := s.End - int64(len(s.History))
			if c.Offset < first || c.Offset > s.End {
				late := c.Offset > 0
				c.Offset = first
				// A live, lagging viewer must not starve input by chasing
				// a constantly advancing history window.
				if late && !s.Ended && first > 0 && c.Offset < s.End-block {
					c.Offset = s.End - block
				}
				r.Reset = true
				if n := bytes.IndexByte(s.History[c.Offset-first:], '\n'); n >= 0 && n < block {
					c.Offset += int64(n + 1)
				}
			}
			end := min(s.End, c.Offset+block)
			r.Data = bytes.Clone(s.History[c.Offset-first : end-first])
			r.Offset = end
			return r
		default:
			return fail("未知操作")
		}
	}
	m.audit(src, c.Kind)
	r := reply{Kind: c.Kind, ID: s.ID, End: s.End, Writer: s.writer == peer, Ended: s.Ended, Cols: s.Cols, Rows: s.Rows}
	if c.Kind == "create" || c.Kind == "attach" {
		r.Widths = s.Widths
		r.ShellWidths = s.ShellWidths
	}
	return r
}
