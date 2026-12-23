// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

// readUntilClosed skips "devices" notices and returns nil once the server
// closes conn; any other message is an error.
func readUntilClosed(ctx context.Context, conn *websocket.Conn) error {
	for {
		msg, err := Read(ctx, conn)
		if err != nil {
			return ctx.Err()
		}
		if msg.Kind != "devices" {
			return fmt.Errorf("unexpected %q", msg.Kind)
		}
	}
}

func TestAccountDevicePresenceAndConsent(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	credentials := Credentials{User: "owner@example.com", Password: "test password 001"}
	owner := seedAccountSession(t, store, server.URL, credentials)
	outsider := seedAccountSession(t, store, server.URL, Credentials{User: "other@example.com", Password: credentials.Password})
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	device := Device{ID: strings.Repeat("a", 32), Name: "Test Mac", Platform: "macos"}
	send := func(conn *websocket.Conn, message Message) {
		t.Helper()
		if err := Write(ctx, conn, message); err != nil {
			t.Fatal(err)
		}
	}
	read := func(conn *websocket.Conn, kind string) Message {
		t.Helper()
		msg, err := Read(ctx, conn)
		if err != nil || msg.Kind != kind {
			t.Fatalf("got %s, want %s: %v", msg.Kind, kind, err)
		}
		return msg
	}
	dial := func(role, token string) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		return conn
	}
	startHost := func() *websocket.Conn {
		t.Helper()
		host := dial("account/host", owner.Token)
		send(host, Message{Kind: "register", Device: &device})
		if msg := read(host, "ready"); !msg.Account || msg.Code != "" {
			t.Fatal("account device unexpectedly issued a code")
		}
		return host
	}
	list := func(token string) []Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", token, nil, 200, &devices)
		return devices
	}
	assertDevice := func(online, accepts, busy bool) {
		t.Helper()
		devices := list(owner.Token)
		if len(devices) != 1 || devices[0].ID != device.ID || devices[0].Online != online || devices[0].Accepts != accepts || devices[0].Busy != busy {
			t.Fatalf("unexpected device status %+v", devices)
		}
	}
	join := func(token string) *websocket.Conn {
		t.Helper()
		viewer := dial("controller", token)
		send(viewer, Message{Kind: "join", Target: device.ID, Mode: ModeControl})
		return viewer
	}

	host := startHost()
	defer host.CloseNow()
	assertDevice(true, false, false)
	var preview bytes.Buffer
	if err := jpeg.Encode(&preview, image.NewRGBA(image.Rect(0, 0, 24, 16)), nil); err != nil {
		t.Fatal(err)
	}
	wallpaperPath := "/api/account/devices/" + device.ID + "/wallpaper"
	accountRequest(t, server.URL, "PUT", wallpaperPath, "", preview.Bytes(), 401, nil)
	accountRequest(t, server.URL, "PUT", wallpaperPath, owner.Token, preview.Bytes(), 204, nil)
	if list(owner.Token)[0].Wallpaper != "" {
		t.Fatal("disabled upload changed device metadata")
	}
	accountRequest(t, server.URL, "GET", wallpaperPath, owner.Token, nil, 404, nil)
	if err := store.setWallpaperUploads(true); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "PUT", wallpaperPath, outsider.Token, preview.Bytes(), 403, nil)
	accountRequest(t, server.URL, "PUT", wallpaperPath, owner.Token, []byte("invalid jpeg"), 400, nil)
	accountRequest(t, server.URL, "PUT", wallpaperPath, owner.Token, preview.Bytes(), 204, nil)
	if list(owner.Token)[0].Wallpaper == "" {
		t.Fatal("device did not advertise its wallpaper")
	}
	if err := store.setWallpaperUploads(false); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "PUT", wallpaperPath, owner.Token, []byte("not a jpeg"), 204, nil)
	accountRequest(t, server.URL, "GET", wallpaperPath, "", nil, 401, nil)
	accountRequest(t, server.URL, "GET", wallpaperPath, outsider.Token, nil, 404, nil)
	var downloaded []byte
	accountRequest(t, server.URL, "GET", wallpaperPath, owner.Token, nil, 200, &downloaded)
	if !bytes.Equal(downloaded, preview.Bytes()) {
		t.Fatal("received wallpaper differs from the uploaded thumbnail")
	}
	accountRequest(t, server.URL, "DELETE", wallpaperPath, owner.Token, nil, 204, nil)
	accountRequest(t, server.URL, "GET", wallpaperPath, owner.Token, nil, 404, nil)
	rejected := join(owner.Token)
	read(rejected, "error")
	rejected.CloseNow()
	host.CloseNow()
	waitOffline := func() {
		t.Helper()
		for devices := list(owner.Token); devices[0].Online; devices = list(owner.Token) {
			select {
			case <-time.After(20 * time.Millisecond):
			case <-ctx.Done():
				t.Fatal("device did not go offline")
			}
		}
	}
	waitOffline()
	assertDevice(false, false, false)
	device.Accepts = true
	host = startHost()
	defer host.CloseNow()
	if len(list(outsider.Token)) != 0 {
		t.Fatal("device visible to another account")
	}
	for _, token := range []string{"", outsider.Token} {
		disallowed := join(token)
		read(disallowed, "error")
		disallowed.CloseNow()
	}
	// Browser WebSockets cannot set authorization headers, so they send the
	// token in the first message. Outsiders and invalid tokens remain rejected.
	for _, token := range []string{"invalid", outsider.Token} {
		disallowed := dial("controller", "")
		send(disallowed, Message{Kind: "join", Target: device.ID, Mode: ModeControl, Token: token})
		read(disallowed, "error")
		disallowed.CloseNow()
	}
	// An explicit header must not be overridden by a token in the message.
	disallowed := dial("controller", outsider.Token)
	send(disallowed, Message{Kind: "join", Target: device.ID, Mode: ModeControl, Token: owner.Token})
	read(disallowed, "error")
	disallowed.CloseNow()

	viewer := dial("controller", "")
	// A legacy login cannot grant itself access by claiming a device or
	// setting verification flags in the join.
	send(viewer, Message{Kind: "join", Target: device.ID, Mode: ModeControl, Token: owner.Token, Source: strings.Repeat("a", 32), Verified: true, Account: true})
	defer viewer.CloseNow()
	if msg := read(host, "request"); !msg.Account || msg.Verified || msg.Mode != ModeControl {
		t.Fatal("unbound account request should require local approval")
	}
	if msg := read(viewer, "waiting"); len(msg.ICEServers) != 0 {
		t.Fatal("issued relay credentials before approval")
	}
	assertDevice(true, true, true)
	disallowed = join(owner.Token)
	read(disallowed, "error")
	disallowed.CloseNow()
	send(host, Message{Kind: "approval", Mode: ModeView})
	if msg := read(viewer, "accepted"); msg.Mode != ModeView {
		t.Fatal("host could not reduce the permission to view only")
	}
	viewer.CloseNow()
	waitOffline()
	assertDevice(false, true, false)
}

func TestRegisterPasswordLength(t *testing.T) {
	store := accountsForTest(t)
	for _, tc := range []struct {
		user, password string
		ok             bool
	}{
		{"short5@example.com", "12345", false},
		{"min6@example.com", "123456", true},
		{"max18@example.com", strings.Repeat("a", 18), true},
		{"long19@example.com", strings.Repeat("a", 19), false},
		{"chinese@example.com", "六个汉字密码", true},
		{"not-an-email", "123456", false},
	} {
		err := store.register(Credentials{User: tc.user, Password: tc.password})
		if (err == nil) != tc.ok {
			t.Fatalf("%s: register error %v, want ok=%v", tc.user, err, tc.ok)
		}
	}
}

func TestAccountInfoRenameAndRemoveDevice(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	owner := seedAccountSession(t, store, server.URL, Credentials{User: "owner@example.com", Password: "secret1"})
	other := seedAccountSession(t, store, server.URL, Credentials{User: "other@example.com", Password: "secret2"})
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	device := Device{ID: strings.Repeat("b", 32), Name: "Host Name", Platform: "windows"}
	path := "/api/account/devices/" + device.ID
	connect := func() *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, "account/host", owner.Token)
		if err != nil {
			t.Fatal(err)
		}
		if err := Write(ctx, conn, Message{Kind: "register", Device: &device}); err != nil {
			t.Fatal(err)
		}
		if msg, err := Read(ctx, conn); err != nil || msg.Kind != "ready" {
			t.Fatalf("register: %v %v", msg.Kind, err)
		}
		return conn
	}
	list := func() []Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", owner.Token, nil, 200, &devices)
		return devices
	}
	var info struct {
		User        string `json:"user"`
		Devices     int    `json:"devices"`
		DeviceLimit int    `json:"deviceLimit"`
	}
	host := connect()
	accountRequest(t, server.URL, "GET", "/api/account", owner.Token, nil, 200, &info)
	if info.User != "owner@example.com" || info.Devices != 1 || info.DeviceLimit != MaxAccountDevices {
		t.Fatalf("account info %+v", info)
	}
	accountRequest(t, server.URL, "GET", "/api/account", "", nil, 401, nil)

	accountRequest(t, server.URL, "PATCH", path, owner.Token, map[string]string{"name": "  Office PC "}, 204, nil)
	accountRequest(t, server.URL, "PATCH", path, owner.Token, map[string]string{"name": " "}, 400, nil)
	accountRequest(t, server.URL, "PATCH", path, other.Token, map[string]string{"name": "Mine"}, 404, nil)
	if d := list(); len(d) != 1 || d[0].Name != "Office PC" || !d[0].Online {
		t.Fatalf("renamed online device %+v", d)
	}

	// The device's next registration keeps the account-chosen name.
	host.Close(websocket.StatusNormalClosure, "")
	waitOffline := func() {
		t.Helper()
		for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(20 * time.Millisecond) {
			if d := list(); len(d) == 1 && !d[0].Online {
				return
			}
		}
		t.Fatal("device stayed online")
	}
	waitOffline()
	host = connect()
	if d := list(); d[0].Name != "Office PC" {
		t.Fatalf("re-registration replaced the name: %+v", d)
	}
	host.Close(websocket.StatusNormalClosure, "")
	waitOffline()

	accountRequest(t, server.URL, "DELETE", path, other.Token, nil, 404, nil)
	accountRequest(t, server.URL, "DELETE", path, owner.Token, nil, 204, nil)
	if d := list(); len(d) != 0 {
		t.Fatalf("removed device still listed: %+v", d)
	}
	accountRequest(t, server.URL, "DELETE", path, owner.Token, nil, 404, nil)
}

func TestSignInBindsDeviceUntilDeleted(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	mac := &LoginDevice{ID: strings.Repeat("c", 32), Name: "Studio Mac", Platform: "macos"}
	phone := &LoginDevice{ID: strings.Repeat("d", 32), Name: "iPhone", Platform: "ios"}
	var phoneSession, again AccountSession
	macSession := seedAccountSession(t, store, server.URL, Credentials{User: "owner@example.com", Password: "secret1", Device: mac})
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1", Device: phone}, 200, &phoneSession)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1",
		Device: &LoginDevice{ID: "bad", Name: "x", Platform: "macos"}}, 400, nil)
	list := func(token string) []Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", token, nil, 200, &devices)
		return devices
	}
	if d := list(macSession.Token); len(d) != 2 || d[0].Online || d[1].Online {
		t.Fatalf("signed-in devices not bound: %+v", d)
	}
	// Signing out keeps the device; signing in again does not duplicate it.
	accountRequest(t, server.URL, "DELETE", "/api/account/session", phoneSession.Token, nil, 204, nil)
	if d := list(macSession.Token); len(d) != 2 {
		t.Fatalf("sign-out removed the device: %+v", d)
	}
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1", Device: phone}, 200, &phoneSession)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1", Device: phone}, 200, &again)
	if d := list(macSession.Token); len(d) != 2 {
		t.Fatalf("repeated sign-in duplicated the device: %+v", d)
	}

	// The phone is online with presence; deleting it from the Mac ends both
	// of its sessions and closes the connection.
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	conn, err := DialAuthorized(ctx, server.URL, "account/presence", phoneSession.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	presence := Device{ID: phone.ID, Name: phone.Name, Platform: phone.Platform}
	if err := Write(ctx, conn, Message{Kind: "register", Device: &presence}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, conn); err != nil || msg.Kind != "ready" {
		t.Fatalf("presence: %v %v", msg.Kind, err)
	}
	accountRequest(t, server.URL, "DELETE", "/api/account/devices/"+phone.ID, macSession.Token, nil, 204, nil)
	if err := readUntilClosed(ctx, conn); err != nil {
		t.Fatal("deleted device's connection stayed open")
	}
	accountRequest(t, server.URL, "GET", "/api/account/devices", phoneSession.Token, nil, 401, nil)
	accountRequest(t, server.URL, "GET", "/api/account/devices", again.Token, nil, 401, nil)
	if d := list(macSession.Token); len(d) != 1 || d[0].ID != mac.ID {
		t.Fatalf("after delete: %+v", d)
	}
	// Signing in on the phone again binds it again.
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1", Device: phone}, 200, &phoneSession)
	if d := list(phoneSession.Token); len(d) != 2 {
		t.Fatalf("re-sign-in did not bind: %+v", d)
	}
}

func TestPresenceClientsHearDeviceChanges(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	var host AccountSession
	watcher := seedAccountSession(t, store, server.URL, Credentials{User: "owner@example.com", Password: "secret1"})
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1"}, 200, &host)
	// Measure the WebSocket exchange separately from password hashing under -race.
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	connect := func(role, token string, device Device) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		if err := Write(ctx, conn, Message{Kind: "register", Device: &device}); err != nil {
			t.Fatal(err)
		}
		if msg, err := Read(ctx, conn); err != nil || msg.Kind != "ready" {
			t.Fatalf("register %s: %v %v", device.Name, msg.Kind, err)
		}
		return conn
	}
	expectDevices := func(conn *websocket.Conn, why string) {
		t.Helper()
		if msg, err := Read(ctx, conn); err != nil || msg.Kind != "devices" {
			t.Fatalf("%s: got %q %v, want devices", why, msg.Kind, err)
		}
	}
	watch := connect("account/presence", watcher.Token, Device{ID: strings.Repeat("a", 32), Name: "Watcher", Platform: "macos"})
	expectDevices(watch, "own presence") // its own registration counts too
	pc := connect("account/host", host.Token, Device{ID: strings.Repeat("b", 32), Name: "PC", Platform: "windows"})
	expectDevices(watch, "host online")
	accountRequest(t, server.URL, "PATCH", "/api/account/devices/"+strings.Repeat("b", 32), watcher.Token, map[string]string{"name": "Office"}, 204, nil)
	expectDevices(watch, "rename")
	pc.Close(websocket.StatusNormalClosure, "")
	expectDevices(watch, "host offline")
}

func accountSocketServer(t *testing.T, store *AccountStore) *httptest.Server {
	t.Helper()
	// Hijacked WebSockets outlive Server.Close. Wait for presence and audit
	// writes before the account store's temporary directory is removed.
	handler := NewServer(ServerConfig{Accounts: store})
	var handlers sync.WaitGroup
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handlers.Add(1)
		defer handlers.Done()
		handler.ServeHTTP(w, r)
	}))
	t.Cleanup(func() { server.Close(); handlers.Wait() })
	return server
}

func TestEventsSocketForBrowsers(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	var host AccountSession
	browser := seedAccountSession(t, store, server.URL, Credentials{User: "owner@example.com", Password: "secret1"})
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{User: "owner@example.com", Password: "secret1"}, 200, &host)
	// Measure the WebSocket exchange separately from password hashing under -race.
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	open := func(token string) (*websocket.Conn, Message) {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, "account/events", "")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		if err := Write(ctx, conn, Message{Kind: "auth", Token: token}); err != nil {
			t.Fatal(err)
		}
		msg, _ := Read(ctx, conn)
		return conn, msg
	}
	if _, msg := open(strings.Repeat("0", 64)); msg.Kind != "error" {
		t.Fatalf("bad token: got %q", msg.Kind)
	}
	events, msg := open(browser.Token)
	if msg.Kind != "ready" {
		t.Fatalf("got %q, want ready", msg.Kind)
	}
	conn, err := DialAuthorized(ctx, server.URL, "account/host", host.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	if err := Write(ctx, conn, Message{Kind: "register", Device: &Device{ID: strings.Repeat("c", 32), Name: "PC", Platform: "windows"}}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, events); err != nil || msg.Kind != "devices" {
		t.Fatalf("got %q %v, want devices", msg.Kind, err)
	}
	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", browser.Token, nil, 200, &devices)
	if len(devices) != 1 { // the browser itself is not a device
		t.Fatalf("devices %+v", devices)
	}
	// Signing out closes the browser's events socket.
	accountRequest(t, server.URL, "DELETE", "/api/account/session", browser.Token, nil, 204, nil)
	if err := readUntilClosed(ctx, events); err != nil {
		t.Fatalf("events stayed open after sign-out: %v", err)
	}
}
