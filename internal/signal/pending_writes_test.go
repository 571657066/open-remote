// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"os"
	"path/filepath"
	"testing"
)

func TestPendingWritesDoNotCountAndAreSwept(t *testing.T) {
	dir := t.TempDir()
	folder := filepath.Join(dir, "devices", "user")
	if err := os.MkdirAll(folder, 0700); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < MaxAccountDevices+8; i++ {
		f, err := os.CreateTemp(folder, pendingPrefix)
		if err != nil {
			t.Fatal(err)
		}
		f.Close()
	}
	if err := os.WriteFile(filepath.Join(folder, "a.json"), []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	entries, _ := os.ReadDir(folder)
	if got := countRecords(entries); got != 1 {
		t.Fatalf("countRecords = %d, want 1", got)
	}
	if _, err := OpenAccounts(dir); err != nil {
		t.Fatal(err)
	}
	entries, _ = os.ReadDir(folder)
	if len(entries) != 1 || entries[0].Name() != "a.json" {
		t.Fatalf("after sweep: %d entries", len(entries))
	}
}
