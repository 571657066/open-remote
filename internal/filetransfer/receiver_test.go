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
