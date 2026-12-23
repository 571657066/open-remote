// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

type unexpectedWallpaperBody struct{ t *testing.T }

func (b unexpectedWallpaperBody) Read([]byte) (int, error) {
	b.t.Fatal("read disabled upload body")
	return 0, nil
}

func TestWallpaperDisabledSkipsBodyAndLateWrite(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	session := seedAccountSession(t, store, server.URL, Credentials{User: "wallpaper@example.com", Password: strings.Repeat("demo", 3)})
	device := strings.Repeat("c", 32)
	req := httptest.NewRequest("PUT", "/api/account/devices/"+device+"/wallpaper", unexpectedWallpaperBody{t})
	req.Header.Set("Authorization", "Bearer "+session.Token)
	res := httptest.NewRecorder()
	server.Config.Handler.ServeHTTP(res, req)
	if res.Code != http.StatusNoContent || res.Header().Get("X-OpenRemote-Wallpaper-Upload") != "disabled" {
		t.Fatalf("unexpected disabled response %v", res.Code)
	}
	if err := store.setWallpaperUploads(true); err != nil {
		t.Fatal(err)
	}
	path := store.wallpaperPath(session.User, device)
	if ok, err := store.saveWallpaper(path, []byte("old")); !ok || err != nil {
		t.Fatal("enabled write", err)
	}
	if err := store.setWallpaperUploads(false); err != nil {
		t.Fatal(err)
	}
	if ok, err := store.saveWallpaper(path, []byte("new")); ok || err != nil {
		t.Fatal("late write accepted", err)
	}
	if got, err := os.ReadFile(path); err != nil || string(got) != "old" {
		t.Fatal("previous image changed", err)
	}
}
