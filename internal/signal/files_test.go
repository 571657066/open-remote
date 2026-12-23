// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func TestFilesHostConcurrentWithDesktopHost(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)

	ctrlDev := Device{ID: strings.Repeat("1", 32), Name: "Controller Mac", Platform: "macos"}
	hostDev := Device{ID: strings.Repeat("2", 32), Name: "Host Win", Platform: "windows", Accepts: true}
	credentials := Credentials{User: "files-test@example.com", Password: "test password 001", Device: &LoginDevice{ID: ctrlDev.ID, Name: ctrlDev.Name, Platform: ctrlDev.Platform}}
	controllerSess := seedAccountSession(t, store, server.URL, credentials)
	credentials.Device = &LoginDevice{ID: hostDev.ID, Name: hostDev.Name, Platform: hostDev.Platform}
	var hostSess AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", credentials, 200, &hostSess)

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	dial := func(role, token string) *websocket.Conn {
		t.Helper()
		c, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { c.CloseNow() })
		return c
	}
	send := func(c *websocket.Conn, m Message) {
		t.Helper()
		if err := Write(ctx, c, m); err != nil {
			t.Fatal(err)
		}
	}
	read := func(c *websocket.Conn, kind string) Message {
		t.Helper()
		m, err := Read(ctx, c)
		if err != nil || m.Kind != kind {
			t.Fatalf("got %q (%s), want %q: %v", m.Kind, m.Error, kind, err)
		}
		return m
	}

	ctrlPresence := dial("account/presence", controllerSess.Token)
	send(ctrlPresence, Message{Kind: "register", Device: &ctrlDev})
	read(ctrlPresence, "ready")

	desktopHost := dial("account/host", hostSess.Token)
	send(desktopHost, Message{Kind: "register", Device: &hostDev})
	read(desktopHost, "ready")

	filesHost := dial("account/files", hostSess.Token)
	send(filesHost, Message{Kind: "register", Device: &hostDev})
	read(filesHost, "ready")

	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", controllerSess.Token, nil, 200, &devices)
	found := false
	for _, device := range devices {
		if device.ID == hostDev.ID {
			found = device.FilesOnline && device.Online
		}
	}
	if !found {
		t.Fatal("device listing did not advertise the independent files host")
	}

	// Start a desktop control session first.
	deskViewer := dial("controller", controllerSess.Token)
	send(deskViewer, Message{Kind: "join", Target: hostDev.ID, Source: ctrlDev.ID, Mode: ModeControl, Profile: "balanced"})
	if req := read(desktopHost, "request"); !req.Account || !req.Verified || req.Assist {
		t.Fatalf("expected a bound desktop: %+v", req)
	}
	read(deskViewer, "waiting")
	send(desktopHost, Message{Kind: "approval", Mode: ModeControl, Audio: true, Clipboard: true})
	read(desktopHost, "accepted")
	read(deskViewer, "accepted")

	// Concurrently start a ModeFiles session to the same host while desktop is busy!
	filesClient := dial("controller", controllerSess.Token)
	send(filesClient, Message{Kind: "join", Target: hostDev.ID, Source: ctrlDev.ID, Mode: ModeFiles})
	req := read(filesHost, "request")
	if req.Mode != ModeFiles || req.Source != ctrlDev.ID || !req.Account || !req.Verified || req.Assist {
		t.Fatalf("unexpected files request: %+v", req)
	}
	read(filesClient, "waiting")

	// A desktop approval must never authorize the independent files session.
	send(filesHost, Message{Kind: "approval", Mode: ModeControl, Files: true})
	read(filesClient, "error")
	read(filesHost, "end")
	if err := readUntilClosed(ctx, filesHost); err != nil {
		t.Fatal(err)
	}

	filesHost = dial("account/files", hostSess.Token)
	send(filesHost, Message{Kind: "register", Device: &hostDev})
	read(filesHost, "ready")
	filesClient = dial("controller", controllerSess.Token)
	send(filesClient, Message{Kind: "join", Target: hostDev.ID, Source: ctrlDev.ID, Mode: ModeFiles})
	read(filesHost, "request")
	read(filesClient, "waiting")
	send(filesHost, Message{Kind: "approval", Mode: ModeFiles, Files: true})
	accHost := read(filesHost, "accepted")
	accClient := read(filesClient, "accepted")
	if accHost.Mode != ModeFiles || !accHost.Files || accClient.Mode != ModeFiles || !accClient.Files {
		t.Fatalf("unexpected files accepted: host=%+v client=%+v", accHost, accClient)
	}

	// Verify SDP exchange passes through the ModeFiles pair.
	send(filesHost, Message{Kind: "offer", SDP: "v=0\r\n"})
	if offer := read(filesClient, "offer"); offer.SDP != "v=0\r\n" {
		t.Fatalf("unexpected offer SDP: %+v", offer)
	}
	send(filesClient, Message{Kind: "answer", SDP: "v=0\r\n"})
	if answer := read(filesHost, "answer"); answer.SDP != "v=0\r\n" {
		t.Fatalf("unexpected answer SDP: %+v", answer)
	}

	// WebSocket handlers finish presence cleanup after the client disconnects.
	// Confirm that they have returned before the temporary account store is removed.
	if err := filesClient.CloseNow(); err != nil {
		t.Fatal(err)
	}
	read(filesHost, "end")
	if err := readUntilClosed(ctx, filesHost); err != nil {
		t.Fatal(err)
	}
	if err := deskViewer.CloseNow(); err != nil {
		t.Fatal(err)
	}
	read(desktopHost, "end")
	if err := readUntilClosed(ctx, desktopHost); err != nil {
		t.Fatal(err)
	}
	accountRequest(t, server.URL, "DELETE", "/api/account/session", controllerSess.Token, nil, 204, nil)
	if err := readUntilClosed(ctx, ctrlPresence); err != nil {
		t.Fatal(err)
	}
}
