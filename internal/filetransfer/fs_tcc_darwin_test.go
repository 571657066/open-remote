// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build darwin

package filetransfer

import (
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestIsMacTCCProtectedPath(t *testing.T) {
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		t.Skip("no home directory")
	}
	protected := []string{
		filepath.Join(home, "Downloads"),
		filepath.Join(home, "Downloads", "sub", "file.txt"),
		filepath.Join(home, "Desktop"),
		filepath.Join(home, "Documents"),
		"/Volumes",
		"/Volumes/External",
	}
	for _, p := range protected {
		if !isMacTCCProtectedPath(p) {
			t.Errorf("expected %q to be TCC-protected", p)
		}
	}
	unprotected := []string{
		"",
		"/",
		"/tmp",
		home,
		filepath.Join(home, "go"),
	}
	for _, p := range unprotected {
		if isMacTCCProtectedPath(p) {
			t.Errorf("expected %q not to be TCC-protected", p)
		}
	}
}

func TestRunWithTCCGuardTimeoutAndCleanup(t *testing.T) {
	origTimeout := tccGuardTimeout
	tccGuardTimeout = 30 * time.Millisecond
	t.Cleanup(func() { tccGuardTimeout = origTimeout })

	// Fast path succeeds normally.
	got, err := runWithTCCGuard(func() (string, error) {
		return "ok", nil
	}, nil)
	if err != nil || got != "ok" {
		t.Fatalf("fast path failed: got=%q err=%v", got, err)
	}

	// Blocked path times out quickly with actionable TCC message and invokes late cleanup.
	unblock := make(chan struct{})
	var cleaned atomic.Bool
	_, err = runWithTCCGuard(func() (string, error) {
		<-unblock
		return "late", nil
	}, func(v string) {
		if v == "late" {
			cleaned.Store(true)
		}
	})
	if err == nil || !strings.Contains(err.Error(), "完全磁盘访问权限") {
		t.Fatalf("expected TCC waiting error, got %v", err)
	}
	close(unblock)
	deadline := time.Now().Add(time.Second)
	for !cleaned.Load() && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if !cleaned.Load() {
		t.Fatalf("expected late cleanup callback to run")
	}
}
