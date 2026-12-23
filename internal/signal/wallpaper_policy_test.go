// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
