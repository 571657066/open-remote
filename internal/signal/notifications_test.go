// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

func TestAdminPushNotificationsEndToEnd(t *testing.T) {
	store := accountsForTest(t)
	adminUser := "admin@example.com"
	server := httptest.NewServer(NewServer(ServerConfig{
		Accounts:    store,
		AdminEmails: ParseAdminEmails(adminUser),
	}))
	defer server.Close()

	// Register admin with 2FA enabled, plus two normal users.
	admin := seedAccountSession(t, store, server.URL, Credentials{User: adminUser, Password: "secret1"})
	_, _, admin = enableTwoFactorForTest(t, server.URL, admin.Token)

	aliceDevice := &LoginDevice{ID: strings.Repeat("a", 32), Name: "Alice Mac", Platform: "macos"}
	alice := seedAccountSession(t, store, server.URL, Credentials{User: "alice@example.com", Password: "secret1", Device: aliceDevice})
	bob := seedAccountSession(t, store, server.URL, Credentials{User: "bob@example.com", Password: "secret1"})

	// Non-admin cannot push or view admin notifications.
	adminRequest(t, server.URL, "GET", "/admin/api/notifications", alice.Token, 403, nil)
	accountRequest(t, server.URL, "POST", "/admin/api/notifications", alice.Token,
		map[string]string{"title": "hi", "body": "no"}, 403, nil)

	// Unauthenticated user cannot read user notifications.
	accountRequest(t, server.URL, "GET", "/api/account/notifications", "", nil, 401, nil)

	// Connect Alice on controller presence WS and Bob on web events WS.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	wsBase := "ws" + strings.TrimPrefix(server.URL, "http")

	aliceWS, _, err := websocket.Dial(ctx, wsBase+"/api/account/presence", &websocket.DialOptions{
		HTTPHeader: http.Header{"Authorization": {"Bearer " + alice.Token}},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer aliceWS.CloseNow()
	if err := wsjson.Write(ctx, aliceWS, Message{
		Kind:   "register",
		Device: &Device{ID: aliceDevice.ID, Name: aliceDevice.Name, Platform: aliceDevice.Platform, Accepts: false},
	}); err != nil {
		t.Fatal(err)
	}
	var ready Message
	if err := wsjson.Read(ctx, aliceWS, &ready); err != nil || ready.Kind != "ready" {
		t.Fatalf("alice presence ready: %+v err=%v", ready, err)
	}

	bobWS, _, err := websocket.Dial(ctx, wsBase+"/api/account/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer bobWS.CloseNow()
	if err := wsjson.Write(ctx, bobWS, Message{Kind: "auth", Token: bob.Token}); err != nil {
		t.Fatal(err)
	}
	if err := wsjson.Read(ctx, bobWS, &ready); err != nil || ready.Kind != "ready" {
		t.Fatalf("bob events ready: %+v err=%v", ready, err)
	}

	// Validation rejects empty title/body and unsafe URL schemes.
	accountRequest(t, server.URL, "POST", "/admin/api/notifications", admin.Token,
		map[string]string{"title": "   ", "body": "hello"}, 400, nil)
	accountRequest(t, server.URL, "POST", "/admin/api/notifications", admin.Token,
		map[string]string{"title": "hello", "body": ""}, 400, nil)
	accountRequest(t, server.URL, "POST", "/admin/api/notifications", admin.Token,
		map[string]string{"title": "hello", "body": "ok", "url": "javascript:alert(1)"}, 400, nil)

	// Admin publishes a notification with category and link.
	var created ServerNotification
	accountRequest(t, server.URL, "POST", "/admin/api/notifications", admin.Token,
		map[string]string{
			"category":  "update",
			"title":     "维护通知",
			"body":      "今晚 23:00 重启升级，预计 2 分钟。",
			"url":       "https://updates.example.org/news",
			"linkLabel": "查看详情",
		}, 201, &created)
	if created.ID == "" || created.Category != "update" || created.Title != "维护通知" ||
		created.URL != "https://updates.example.org/news" || created.LinkLabel != "查看详情" || created.Author != adminUser {
		t.Fatalf("unexpected created notification: %+v", created)
	}

	// Both Alice (presence) and Bob (events) receive real-time "notifications" signal.
	readKind := func(conn *websocket.Conn, want string) {
		t.Helper()
		for {
			var m Message
			if err := wsjson.Read(ctx, conn, &m); err != nil {
				t.Fatalf("waiting for %s: %v", want, err)
			}
			if m.Kind == want {
				return
			}
		}
	}
	readKind(aliceWS, "notifications")
	readKind(bobWS, "notifications")

	// Both users fetch the notification over HTTP (author omitted on user API).
	var aliceList []ServerNotification
	accountRequest(t, server.URL, "GET", "/api/account/notifications", alice.Token, nil, 200, &aliceList)
	if len(aliceList) != 1 || aliceList[0].ID != created.ID || aliceList[0].Body != "今晚 23:00 重启升级，预计 2 分钟。" || aliceList[0].Author != "" {
		t.Fatalf("unexpected user notifications: %+v", aliceList)
	}

	// Admin list includes author.
	var adminList []ServerNotification
	adminRequest(t, server.URL, "GET", "/admin/api/notifications", admin.Token, 200, &adminList)
	if len(adminList) != 1 || adminList[0].Author != adminUser {
		t.Fatalf("unexpected admin notifications: %+v", adminList)
	}

	// Admin deletes the notification; clients are notified and list becomes empty.
	adminRequest(t, server.URL, "DELETE", "/admin/api/notifications/"+created.ID, admin.Token, 204, nil)
	readKind(aliceWS, "notifications")
	readKind(bobWS, "notifications")
	accountRequest(t, server.URL, "GET", "/api/account/notifications", bob.Token, nil, 200, &aliceList)
	if len(aliceList) != 0 {
		t.Fatalf("expected empty list after delete, got %+v", aliceList)
	}
}
