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
