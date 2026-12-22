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
