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

package signal

import (
	"os"
	"testing"
)

func TestWallpaperPolicyPersistence(t *testing.T) {
	store, err := OpenAccounts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	reopen := func(want bool) {
		t.Helper()
		s, err := OpenAccounts(store.directory)
		if err != nil {
			t.Fatal(err)
		}
		if s.wallpaperUploadAllowed() != want {
			t.Fatalf("reopened upload setting, want %t", want)
		}
	}
	reopen(false)
	if err := store.setWallpaperUploads(true); err != nil {
		t.Fatal(err)
	}
	reopen(true)
	if err := store.setWallpaperUploads(false); err != nil {
		t.Fatal(err)
	}
	reopen(false)
	if err := os.WriteFile(store.wallpaperPolicyPath(), []byte("true garbage"), 0600); err != nil {
		t.Fatal(err)
	}
	reopen(false)
	if err := os.Remove(store.wallpaperPolicyPath()); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(store.wallpaperPolicyPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if store.setWallpaperUploads(true) == nil || store.wallpaperUploadAllowed() {
		t.Fatal("failed save must not change the effective policy")
	}
}

func TestWallpaperWriteRequiresCurrentPermission(t *testing.T) {
	store, err := OpenAccounts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	path := store.wallpaperPath("demo@example.com", "sample-device")
	write := func(body string, want bool) {
		t.Helper()
		saved, err := store.saveWallpaper(path, []byte(body))
		if err != nil || saved != want {
			t.Fatalf("saveWallpaper: saved=%t, err=%v, want saved=%t", saved, err, want)
		}
	}

	write("before opt-in", false)
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("disabled upload created a file or failed unexpectedly: %v", err)
	}
	if err := store.setWallpaperUploads(true); err != nil {
		t.Fatal(err)
	}
	write("approved", true)
	if err := store.setWallpaperUploads(false); err != nil {
		t.Fatal(err)
	}
	write("late upload", false)
	got, err := os.ReadFile(path)
	if err != nil || string(got) != "approved" {
		t.Fatalf("revoked upload changed the stored image: %v", err)
	}
}
