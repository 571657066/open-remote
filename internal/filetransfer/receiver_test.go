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

func TestReceiveNoOverwriteAndNoPartialFiles(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "ready.txt"), []byte("existing"), 0600); err != nil {
		t.Fatal(err)
	}
	r, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	command := func(body string, state string) Message {
		t.Helper()
		reply, sent := r.Handle(true, []byte(body))
		if !sent || reply.Kind != state {
			t.Fatalf("reply=%+v expected=%s", reply, state)
		}
		return reply
	}
	command(`{"kind":"offer","name":"../forbidden.txt","size":5}`, "error")
	command(`{"kind":"offer","name":"ready.txt","size":3}`, "ready")
	r.Handle(false, []byte("ok"))
	command(`{"kind":"finish"}`, "error")
	command(`{"kind":"offer","name":"ready.txt","size":3}`, "ready")
	r.Handle(false, []byte("new"))
	final := command(`{"kind":"finish"}`, "saved")
	if final.Name != "ready (1).txt" {
		t.Fatalf("overwrite or message error: %+v", final)
	}
	original, _ := os.ReadFile(filepath.Join(dir, "ready.txt"))
	result, _ := os.ReadFile(filepath.Join(dir, final.Name))
	if string(original) != "existing" || string(result) != "new" {
		t.Fatal("file contents did not match")
	}
	command(`{"kind":"offer","name":"cancelled.txt","size":3}`, "ready")
	r.Close()
	items, err := os.ReadDir(dir)
	if err != nil || len(items) != 2 {
		t.Fatalf("unfinished files remained: %v, %v", items, err)
	}
}
