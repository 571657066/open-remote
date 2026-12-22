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
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestAccountDeviceBindings(t *testing.T) {
	a, b := strings.Repeat("a", 32), strings.Repeat("b", 32)
	host := identity{User: "alice@example.com", Device: b}
	base := joinRequest{viewerIdentity: identity{User: host.User, Device: a}, account: true, source: a}
	if !base.boundDevices(host, b) {
		t.Fatal("distinct bound identities on the same account")
	}
	for name, change := range map[string]func(*joinRequest, *identity){
		"browser":        func(r *joinRequest, _ *identity) { r.viewerIdentity.Device = "" },
		"unbound host":   func(_ *joinRequest, h *identity) { h.Device = "" },
		"other account":  func(r *joinRequest, _ *identity) { r.viewerIdentity.User = "bob@example.com" },
		"missing source": func(r *joinRequest, _ *identity) { r.source = "" },
		"wrong source":   func(r *joinRequest, _ *identity) { r.source = strings.Repeat("c", 32) },
		"wrong host":     func(_ *joinRequest, h *identity) { h.Device = strings.Repeat("c", 32) },
		"self":           func(r *joinRequest, _ *identity) { r.viewerIdentity.Device, r.source = b, b },
		"assist":         func(r *joinRequest, _ *identity) { r.assist, r.verified = true, true },
		"anonymous":      func(r *joinRequest, _ *identity) { r.account = false },
	} {
		r, h := base, host
		change(&r, &h)
		if r.boundDevices(h, b) {
			t.Errorf("accepted %s", name)
		}
	}
}

func TestBrowserSignInIsNotADevice(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	browser := &LoginDevice{ID: strings.Repeat("e", 32), Name: "Web 浏览器", Platform: "web"}
	session := seedAccountSession(t, store, server.URL, Credentials{User: "owner@example.com", Password: strings.Repeat("demo", 3), Device: browser})
	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", session.Token, nil, 200, &devices)
	var info struct {
		Devices int `json:"devices"`
	}
	accountRequest(t, server.URL, "GET", "/api/account", session.Token, nil, 200, &info)
	if len(devices) != 0 || info.Devices != 0 {
		t.Fatal("browser session counted as a device")
	}
	// A web device stored by an older build stays hidden.
	if _, err := store.saveDevice("owner@example.com", Device{ID: browser.ID, Name: browser.Name, Platform: "web"}, false); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "GET", "/api/account/devices", session.Token, nil, 200, &devices)
	if len(devices) != 0 {
		t.Fatal("stored web device listed")
	}
}

func TestDeviceListsRemainSeparateAcrossAccounts(t *testing.T) {
	store := accountsForTest(t)
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store}))
	defer server.Close()
	signIn := func(user string) AccountSession {
		t.Helper()
		return seedAccountSession(t, store, server.URL, Credentials{User: user, Password: strings.Repeat("demo", 3)})
	}
	first := signIn("one@example.com")
	second := signIn("two@example.com")
	id := strings.Repeat("d", 32)
	save := func(session AccountSession, name string) {
		t.Helper()
		_, err := store.saveDevice(session.User, Device{ID: id, Name: name, Platform: "linux"}, false)
		if err != nil {
			t.Fatal(err)
		}
	}
	list := func(session AccountSession) []Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", session.Token, nil, 200, &devices)
		return devices
	}
	save(first, "First desktop")
	if len(list(second)) != 0 {
		t.Fatal("device visible to an unrelated account")
	}
	save(second, "Second desktop")
	for _, tc := range []struct {
		session AccountSession
		name    string
	}{{first, "First desktop"}, {second, "Second desktop"}} {
		devices := list(tc.session)
		if len(devices) != 1 || devices[0].ID != id || devices[0].Name != tc.name {
			t.Fatal("shared device identifier mixed account records")
		}
	}
}

func TestDeviceRemovalPreservesOtherAccountWallpaper(t *testing.T) {
	store := accountsForTest(t)
	if err := store.setWallpaperUploads(true); err != nil {
		t.Fatal(err)
	}
	id := strings.Repeat("e", 32)
	first, second := "first@example.com", "second@example.com"
	for _, user := range []string{first, second} {
		if _, err := store.saveDevice(user, Device{ID: id, Name: "Desktop", Platform: "linux"}, false); err != nil {
			t.Fatal(err)
		}
		if ok, err := store.saveWallpaper(store.wallpaperPath(user, id), []byte("preview-"+user)); err != nil || !ok {
			t.Fatalf("saving preview: %v", err)
		}
	}
	if err := store.removeDevice(first, id); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(store.wallpaperPath(first, id)); !os.IsNotExist(err) {
		t.Fatal("removed device retained a preview")
	}
	if _, err := store.boundDevice(second, id); err != nil {
		t.Fatal("unrelated device removed")
	}
	if data, err := os.ReadFile(store.wallpaperPath(second, id)); err != nil || string(data) != "preview-"+second {
		t.Fatal("unrelated preview changed")
	}
}
