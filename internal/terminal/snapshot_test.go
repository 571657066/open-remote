// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package terminal

import (
	"fmt"
	"io"
	"strings"
	"sync"
	"testing"
	"time"
)

type pipeConsole struct {
	pr   *io.PipeReader
	pw   *io.PipeWriter
	mu   sync.Mutex
	cols int
	rows int
}

func newPipeConsole(cols, rows int) *pipeConsole {
	pr, pw := io.Pipe()
	return &pipeConsole{pr: pr, pw: pw, cols: cols, rows: rows}
}

func (c *pipeConsole) Read(b []byte) (int, error)  { return c.pr.Read(b) }
func (c *pipeConsole) Write(b []byte) (int, error) { return len(b), nil }
func (c *pipeConsole) Close() error                { _ = c.pw.Close(); return c.pr.Close() }
func (c *pipeConsole) Resize(cols, rows int) error {
	c.mu.Lock()
	c.cols, c.rows = cols, rows
	c.mu.Unlock()
	return nil
}

func screenRowText(t *termScreen, row int) string {
	cur := t.active()
	var b strings.Builder
	for _, c := range cur.lines[row] {
		if c.width == 0 {
			continue
		}
		if c.text == "" {
			b.WriteByte(' ')
		} else {
			b.WriteString(c.text)
		}
	}
	return strings.TrimRight(b.String(), " ")
}

func TestLiveSnapshotReturnsCurrentScreenOnly(t *testing.T) {
	m, _ := fixture(t)
	var proc *pipeConsole
	m.start = func(cols, rows int) (console, error) {
		proc = newPipeConsole(cols, rows)
		return proc, nil
	}

	r := m.handle("a", "mac", command{Kind: "create", Cols: 40, Rows: 5})
	if r.Error != "" {
		t.Fatal(r.Error)
	}
	id := r.ID

	var sb strings.Builder
	for i := 1; i <= 50; i++ {
		fmt.Fprintf(&sb, "line-%03d\r\n", i)
	}
	sb.WriteString("PS> ready")
	if _, err := proc.pw.Write([]byte(sb.String())); err != nil {
		t.Fatal(err)
	}

	wantEnd := int64(sb.Len())
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		snap := m.handle("a", "mac", command{Kind: "pull", ID: id, Offset: 0, Snapshot: true})
		if snap.End == wantEnd {
			if !snap.Snapshot {
				t.Fatalf("expected Snapshot=true, got %+v", snap)
			}
			if snap.Offset != wantEnd {
				t.Fatalf("expected Offset=%d, got %d", wantEnd, snap.Offset)
			}
			got := string(snap.Data)
			if strings.Contains(got, "line-001") || strings.Contains(got, "line-040") {
				t.Fatalf("snapshot should not include scrolled-off history: %q", got)
			}
			for _, want := range []string{"line-047", "line-048", "line-049", "line-050", "PS> ready"} {
				if !strings.Contains(got, want) {
					t.Fatalf("snapshot missing %q: %q", want, got)
				}
			}
			// Round-trip the snapshot into a clean screen and verify exact rows and cursor.
			replay := newTermScreen(40, 5)
			replay.Write(snap.Data)
			if gotRow := screenRowText(replay, 4); gotRow != "PS> ready" {
				t.Fatalf("expected bottom row 'PS> ready', got %q", gotRow)
			}
			if replay.active().cx != len("PS> ready") || replay.active().cy != 4 {
				t.Fatalf("unexpected cursor (%d,%d)", replay.active().cx, replay.active().cy)
			}
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("timed out waiting for PTY bytes")
}

func TestEndedSessionIgnoresSnapshotAndServesFullHistory(t *testing.T) {
	m, _ := fixture(t)
	var proc *pipeConsole
	m.start = func(cols, rows int) (console, error) {
		proc = newPipeConsole(cols, rows)
		return proc, nil
	}

	id := m.handle("a", "mac", command{Kind: "create", Cols: 40, Rows: 4}).ID
	payload := "first-line\r\nsecond-line\r\nthird-line\r\nfourth-line\r\nfifth-line\r\n"
	_, _ = proc.pw.Write([]byte(payload))
	_ = proc.pw.Close()

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		r := m.handle("a", "mac", command{Kind: "pull", ID: id, Offset: 0, Snapshot: true})
		if r.Ended {
			if r.Snapshot {
				t.Fatalf("ended session must serve history, not snapshot: %+v", r)
			}
			if string(r.Data) != payload {
				t.Fatalf("expected full history %q, got %q", payload, string(r.Data))
			}
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("timed out waiting for session end")
}

func TestTermScreenConPTYColorsAltScreenAndCJK(t *testing.T) {
	s := newTermScreen(30, 6)
	// Simulate ConPTY cursor positioning + erase line + RGB colors + CJK.
	s.Write([]byte("\x1b[2J\x1b[1;1H\x1b[38;2;255;80;40m错误：中文测试\x1b[0m\x1b[K"))
	s.Write([]byte("\x1b[2;1H\x1b[38;5;120m256color\x1b[0m"))
	s.Write([]byte("\x1b[3;1Hline-three"))
	s.Write([]byte("\x1b[3;6H\x1b[K")) // erase from col 6 onward -> "line-"

	snap := s.Snapshot()
	replay := newTermScreen(30, 6)
	replay.Write(snap)
	if got := screenRowText(replay, 0); got != "错误：中文测试" {
		t.Fatalf("row 0 mismatch: %q", got)
	}
	if got := screenRowText(replay, 1); got != "256color" {
		t.Fatalf("row 1 mismatch: %q", got)
	}
	if got := screenRowText(replay, 2); got != "line-" {
		t.Fatalf("row 2 mismatch: %q", got)
	}
	if !strings.Contains(string(snap), "38;2;255;80;40") {
		t.Fatalf("missing RGB SGR in snapshot: %q", string(snap))
	}

	// Alternate screen buffer with DEC private modes enabled.
	s.Write([]byte("\x1b[?1049h\x1b[?1h\x1b[?25l\x1b[?2004h\x1b[1;1HVIM-ALT-SCREEN"))
	altSnap := s.Snapshot()
	altReplay := newTermScreen(30, 6)
	altReplay.Write(altSnap)
	if !altReplay.useAlt || !altReplay.appCursor || !altReplay.cursorHidden || !altReplay.bracketedPaste {
		t.Fatalf("alt modes lost: alt=%v app=%v hidden=%v paste=%v",
			altReplay.useAlt, altReplay.appCursor, altReplay.cursorHidden, altReplay.bracketedPaste)
	}
	if got := screenRowText(altReplay, 0); got != "VIM-ALT-SCREEN" {
		t.Fatalf("alt row 0 mismatch: %q", got)
	}

	// Exit alternate screen -> restores main screen.
	s.Write([]byte("\x1b[?25h\x1b[?1l\x1b[?1049l"))
	backSnap := s.Snapshot()
	backReplay := newTermScreen(30, 6)
	backReplay.Write(backSnap)
	if backReplay.useAlt {
		t.Fatal("expected normal screen after ?1049l")
	}
	if got := screenRowText(backReplay, 0); got != "错误：中文测试" {
		t.Fatalf("main screen not restored: %q", got)
	}
}

func TestTermScreenResizeAndConcurrentSnapshot(t *testing.T) {
	m, _ := fixture(t)
	var proc *pipeConsole
	m.start = func(cols, rows int) (console, error) {
		proc = newPipeConsole(cols, rows)
		return proc, nil
	}

	id := m.handle("a", "mac", command{Kind: "create", Cols: 80, Rows: 24}).ID

	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		for i := range 200 {
			_, _ = fmt.Fprintf(proc.pw, "\x1b[32mmsg-%d\x1b[0m\r\n", i)
		}
	}()
	go func() {
		defer wg.Done()
		for i := range 40 {
			cols := 60 + (i % 40)
			rows := 18 + (i % 12)
			r := m.handle("a", "mac", command{Kind: "resize", ID: id, Cols: cols, Rows: rows})
			if r.Error != "" {
				t.Errorf("resize failed: %s", r.Error)
			}
			snap := m.handle("a", "mac", command{Kind: "pull", ID: id, Offset: 0, Snapshot: true})
			if len(snap.Data) > maxSnapshotBytes {
				t.Errorf("snapshot exceeded limit: %d", len(snap.Data))
			}
		}
	}()
	wg.Wait()

	final := m.handle("a", "mac", command{Kind: "resize", ID: id, Cols: 112, Rows: 34})
	if final.Error != "" {
		t.Fatal(final.Error)
	}
	proc.mu.Lock()
	gotCols, gotRows := proc.cols, proc.rows
	proc.mu.Unlock()
	if gotCols != 112 || gotRows != 34 {
		t.Fatalf("PTY not resized: got %dx%d", gotCols, gotRows)
	}
}

func TestTermScreenSnapshotCappedUnderDataChannelLimit(t *testing.T) {
	s := newTermScreen(200, 120)
	var sb strings.Builder
	for y := 1; y <= 120; y++ {
		fmt.Fprintf(&sb, "\x1b[%d;1H", y)
		for x := range 200 {
			fmt.Fprintf(&sb, "\x1b[38;2;%d;%d;%dm#", (x*3)%255, (y*5)%255, (x+y)%255)
		}
	}
	s.Write([]byte(sb.String()))
	snap := s.Snapshot()
	if len(snap) == 0 || len(snap) > maxSnapshotBytes {
		t.Fatalf("unexpected snapshot size %d (cap %d)", len(snap), maxSnapshotBytes)
	}
}
