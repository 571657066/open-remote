// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package terminal

import (
	"bytes"
	"io"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

type fakeConsole struct {
	sync.Once
	quit chan struct{}
	bytes.Buffer
}

func (f *fakeConsole) Read([]byte) (int, error) { <-f.quit; return 0, io.EOF }
func (f *fakeConsole) Close() error             { f.Do(func() { close(f.quit) }); return nil }
func (f *fakeConsole) Resize(int, int) error    { return nil }
func fixture(t *testing.T) (*manager, *time.Time) {
	t.Helper()
	now := time.Unix(1800000000, 0)
	m, e := newManager(t.TempDir(), func() time.Time { return now })
	if e != nil {
		t.Fatal(e)
	}
	m.start = func(int, int) (console, error) { return &fakeConsole{quit: make(chan struct{})}, nil }
	t.Cleanup(func() {
		if !m.closed {
			if e := m.close(); e != nil {
				t.Error(e)
			}
		}
	})
	return m, &now
}
func create(t *testing.T, m *manager) string {
	t.Helper()
	r := m.handle("a", "phone", command{Kind: "create", Cols: 80, Rows: 24})
	if !r.Writer || r.ID == "" {
		t.Fatal(r)
	}
	return r.ID
}
func TestTransferAndReplay(t *testing.T) {
	m, _ := fixture(t)
	id := create(t, m)
	run := func(peer, kind string) reply {
		return m.handle(peer, peer, command{ID: id, Kind: kind, Data: []byte("secret")})
	}
	if run("b", "attach").Writer || run("b", "input").Error == "" || run("b", "terminate").Error == "" {
		t.Fatal("reader changed session")
	}
	run("b", "take")
	if !run("a", "pull").Pending || run("b", "allow").Error == "" {
		t.Fatal("request not fenced")
	}
	run("a", "allow")
	if run("a", "input").Error == "" || run("b", "input").Error != "" {
		t.Fatal("writer not transferred")
	}
	s := m.sessions[id]
	s.History = []byte("old\nnext")
	s.End = 100
	r := run("b", "pull")
	if !r.Reset || string(r.Data) != "next" || r.Offset != 100 {
		t.Fatal(r)
	}
	r = m.handle("b", "b", command{Kind: "pull", ID: id, Offset: 98})
	if r.Reset || string(r.Data) != "xt" {
		t.Fatal(r)
	}
	run("b", "detach")
	if s.Expires != 0 {
		t.Fatal("reader remains")
	}
	run("a", "detach")
	if s.Expires == 0 || s.Ended {
		t.Fatal("last detach")
	}
	if err := m.flush(); err != nil {
		t.Fatal(err)
	}
	log, err := os.ReadFile(filepath.Join(m.dir, "audit.json"))
	if err != nil || bytes.Contains(log, []byte("secret")) || bytes.Contains(log, []byte("next")) {
		t.Fatal("audit leaked data")
	}
}
func TestRestartExpiryAndLimit(t *testing.T) {
	m, now := fixture(t)
	id := create(t, m)
	s := m.sessions[id]
	s.History = []byte("历史")
	s.End = int64(len(s.History))
	for i := 1; i < 8; i++ {
		create(t, m)
	}
	if r := m.handle("a", "a", command{Kind: "create", Cols: 80, Rows: 24}); r.Error == "" {
		t.Fatal("quota")
	}
	if err := m.close(); err != nil {
		t.Fatal(err)
	}
	restarted, err := newManager(m.dir, m.now)
	if err != nil {
		t.Fatal(err)
	}
	r := restarted.handle("new", "phone", command{Kind: "attach", ID: id})
	if !r.Ended || r.Writer {
		t.Fatal(r)
	}
	if r = restarted.handle("new", "phone", command{Kind: "pull", ID: id}); string(r.Data) != "历史" {
		t.Fatal(r)
	}
	*now = now.Add(retention - time.Second)
	if err := restarted.flush(); err != nil || len(restarted.sessions) != 8 {
		t.Fatal("premature expiry", err)
	}
	*now = now.Add(time.Second)
	if err := restarted.flush(); err != nil || len(restarted.sessions) != 0 {
		t.Fatal("expiry", err)
	}
	if _, err = os.Stat(filepath.Join(m.dir, id+".json")); !os.IsNotExist(err) {
		t.Fatal("history remains")
	}
	*now = now.Add(31 * 24 * time.Hour)
	if err := restarted.flush(); err != nil || len(restarted.log) != 0 {
		t.Fatal("audit retention", err)
	}
}
func TestRejectUnknownAndRevoked(t *testing.T) {
	m, _ := fixture(t)
	if m.handle("", "", command{Kind: "list"}).Error == "" {
		t.Fatal("no identity")
	}
	if m.handle("peer", "src", command{Kind: "input", ID: uid()}).Error == "" {
		t.Fatal("unknown")
	}
	if err := m.close(); err != nil {
		t.Fatal(err)
	}
	if m.handle("peer", "src", command{Kind: "create", Cols: 80, Rows: 24}).Error == "" {
		t.Fatal("closed")
	}
}

func TestAuditThirtyDayBoundary(t *testing.T) {
	m, now := fixture(t)
	m.audit("first", "approve")
	*now = now.Add(time.Second)
	m.audit("second", "disconnect")
	*now = now.Add(30*24*time.Hour - 2*time.Second)
	if err := m.flush(); err != nil || len(m.log) != 2 {
		t.Fatal("audit expired early", err)
	}
	*now = now.Add(time.Second)
	if err := m.flush(); err != nil || len(m.log) != 1 || m.log[0].Source != "second" {
		t.Fatal("wrong event retained at 30 days", err)
	}
	reopened, err := newManager(m.dir, m.now)
	if err != nil || len(reopened.log) != 1 || reopened.log[0].Source != "second" {
		t.Fatal("audit retention not persisted", err)
	}
}
