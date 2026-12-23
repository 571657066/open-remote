// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package filetransfer

import (
	"os"
	"path/filepath"
	"testing"
)

func TestCancelKeepsReceiverUsable(t *testing.T) {
	dir := t.TempDir()
	r, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	if reply, _ := r.Handle(true, []byte(`{"kind":"offer","name":"old.txt","size":4}`)); reply.Kind != "ready" {
		t.Fatal("first offer rejected")
	}
	r.Cancel()
	if reply, _ := r.Handle(true, []byte(`{"kind":"offer","name":"new.txt","size":4}`)); reply.Kind != "ready" {
		t.Fatal("receiver closed after cancel")
	}
	r.Handle(false, []byte("data"))
	if reply, _ := r.Handle(true, []byte(`{"kind":"finish"}`)); reply.Kind != "saved" {
		t.Fatal("new transfer failed")
	}
	if data, err := os.ReadFile(filepath.Join(dir, "new.txt")); err != nil || string(data) != "data" {
		t.Fatal("new file differs")
	}
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) != 1 {
		t.Fatal("partial upload remained")
	}
}
