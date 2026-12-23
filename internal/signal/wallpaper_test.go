// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"net/http/httptest"
	"testing"
)

func TestAdminWallpaperUpload(t *testing.T) {
	store := accountsForTest(t)
	const email = "admin@example.com"
	server := httptest.NewServer(NewServer(ServerConfig{Accounts: store, AdminEmails: []string{email}}))
	defer server.Close()
	admin := seedAccountSession(t, store, server.URL, Credentials{User: email, Password: "admin password 123"})
	user := seedAccountSession(t, store, server.URL, Credentials{User: "user@example.com", Password: "user password 123"})
	const path = "/admin/api/config/wallpaper-upload"
	enable := map[string]bool{"enabled": true}
	accountRequest(t, server.URL, "PUT", path, "", enable, 401, nil)
	accountRequest(t, server.URL, "PUT", path, user.Token, enable, 403, nil)
	accountRequest(t, server.URL, "PUT", path, admin.Token, enable, 403, nil)
	_, _, admin = enableTwoFactorForTest(t, server.URL, admin.Token)
	check := func(want bool) {
		t.Helper()
		for endpoint, token := range map[string]string{"/admin/api/config": admin.Token, "/api/account": user.Token} {
			var data map[string]any
			accountRequest(t, server.URL, "GET", endpoint, token, nil, 200, &data)
			if data["wallpaperUploadEnabled"] != want {
				t.Fatalf("%s: want wallpaper upload %t", endpoint, want)
			}
		}
	}
	for _, invalid := range []string{`{}`, `{"enabled":null}`, `{"enabled":"true"}`, `{"enabled":true,"other":true}`} {
		accountRequest(t, server.URL, "PUT", path, admin.Token, []byte(invalid), 400, nil)
	}
	check(false)
	accountRequest(t, server.URL, "PUT", path, admin.Token, enable, 204, nil)
	check(true)
	accountRequest(t, server.URL, "PUT", path, admin.Token, map[string]bool{"enabled": false}, 204, nil)
	check(false)
	var log struct {
		Events []AuditEvent `json:"events"`
	}
	adminRequest(t, server.URL, "GET", "/admin/api/events?type=admin_wallpaper_upload", admin.Token, 200, &log)
	if len(log.Events) != 2 || log.Events[0].Actor != email || log.Events[0].Detail != "false" || log.Events[1].Detail != "true" {
		t.Fatalf("unexpected changes %+v", log.Events)
	}
}
