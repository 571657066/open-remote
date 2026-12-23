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
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func TestDeviceUpdateReportsOnlyAfterUpdatedHostReturns(t *testing.T) {
	store := accountsForTest(t)
	handler := NewServer(ServerConfig{
		Accounts:      store,
		Compatibility: Compatibility{ServerVersion: "0.3.0", MinimumHost: "0.2.0", ForceHostUpdate: true},
	})
	var handlers sync.WaitGroup
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handlers.Add(1)
		defer handlers.Done()
		handler.ServeHTTP(w, r)
	}))
	var connections []*websocket.Conn
	defer func() {
		for _, conn := range connections {
			conn.CloseNow()
		}
		server.Close()
		// httptest does not wait for hijacked WebSocket handlers.
		handlers.Wait()
	}()
	viewerID, hostID, forcedID := strings.Repeat("a", 32), strings.Repeat("b", 32), strings.Repeat("c", 32)
	owner := Credentials{User: "updates@example.com", Password: "testpassword",
		Device: &LoginDevice{ID: viewerID, Name: "Controller", Platform: "macos"}}
	viewer := seedAccountSession(t, store, server.URL, owner)
	login := func(id, name string) AccountSession {
		t.Helper()
		credentials := owner
		credentials.Device = &LoginDevice{ID: id, Name: name, Platform: "windows"}
		var session AccountSession
		accountRequest(t, server.URL, "POST", "/api/accounts/login", "", credentials, 200, &session)
		return session
	}
	target := login(hostID, "Manual host")
	forced := login(forcedID, "Opted-in host")
	foreign := seedAccountSession(t, store, server.URL, Credentials{
		User: "other-updates@example.com", Password: "testpassword",
		Device: &LoginDevice{ID: strings.Repeat("d", 32), Name: "Other account", Platform: "macos"},
	})
	// Account setup hashes four passwords and does not use the socket deadline.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	next := func(conn *websocket.Conn, kind string) Message {
		t.Helper()
		for {
			msg, err := Read(ctx, conn)
			if err != nil {
				t.Fatal(err)
			}
			if msg.Kind == kind {
				return msg
			}
			if msg.Kind != "devices" {
				t.Fatalf("expected %s, got %+v", kind, msg)
			}
		}
	}
	register := func(role string, session AccountSession, device Device) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, session.Token)
		if err != nil {
			t.Fatal(err)
		}
		connections = append(connections, conn)
		if err := Write(ctx, conn, Message{Kind: "register", Device: &device}); err != nil {
			t.Fatal(err)
		}
		next(conn, "ready")
		return conn
	}
	assertJoin := func(targetID, expected string) {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, "controller", viewer.Token)
		if err != nil {
			t.Fatal(err)
		}
		defer conn.CloseNow()
		if err := Write(ctx, conn, Message{Kind: "join", Mode: ModeControl, Source: viewerID, Target: targetID}); err != nil {
			t.Fatal(err)
		}
		if msg := next(conn, "error"); msg.ErrorCode != expected {
			t.Fatalf("expected %q, got %+v", expected, msg)
		}
	}
	hostDevice := Device{ID: hostID, Platform: "windows", Name: "Manual host",
		AppVersion: "0.1.0", AppBuild: "9", Protocol: controlProtocol, CanUpdate: true}
	presence := register("account/presence", target, hostDevice)
	host := register("account/host", target, Device{
		ID: hostID, Platform: "windows", Name: "Manual host", Accepts: true,
	})
	assertJoin(hostID, "host_version_too_low")
	path := "/api/account/devices/" + hostID + "/update"
	accountRequest(t, server.URL, "POST", path, foreign.Token, nil, 404, nil)
	accountRequest(t, server.URL, "POST", path, target.Token, nil, 403, nil)
	var requested deviceUpdate
	accountRequest(t, server.URL, "POST", path, viewer.Token, map[string]bool{"forced": true}, 202, &requested)
	if msg := next(presence, "device-update"); msg.Update == nil || msg.Update.ID != requested.ID ||
		msg.Update.Forced || msg.Update.Minimum != "0.2.0" {
		t.Fatalf("wrong manual update: %+v", msg.Update)
	}
	var duplicate deviceUpdate
	accountRequest(t, server.URL, "POST", path, viewer.Token, nil, 202, &duplicate)
	if duplicate.ID != requested.ID {
		t.Fatal("the same host received duplicate jobs")
	}
	report := func(token, phase, version string, expected int) {
		t.Helper()
		accountRequest(t, server.URL, "PUT", "/api/account/device-update", token,
			map[string]string{"id": requested.ID, "phase": phase, "version": version}, expected, nil)
	}
	report(viewer.Token, "downloading", "", 410)
	report(target.Token, "restarting", "0.2.0", 409)
	report(target.Token, "downloading", "", 200)
	report(target.Token, "restarting", "0.1.5", 409)
	report(target.Token, "restarting", "0.2.0", 200)
	assertJoin(hostID, "host_updating")
	status := func() deviceUpdate {
		t.Helper()
		var response struct {
			Version string
			Job     deviceUpdate
		}
		accountRequest(t, server.URL, "GET", path, viewer.Token, nil, 200, &response)
		return response.Job
	}
	presence.CloseNow()
	// Wait for the broker to finish removing the first presence registration.
	for {
		if err := ctx.Err(); err != nil {
			t.Fatalf("first presence did not disconnect: %v", err)
		}
		var value struct{ Online bool }
		accountRequest(t, server.URL, "GET", path, viewer.Token, nil, 200, &value)
		if !value.Online {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	hostDevice.AppVersion = "0.2.0"
	register("account/presence", target, hostDevice)
	if job := status(); job.Phase != "restarting" || job.RestartAt == 0 {
		t.Fatalf("new GUI presence completed the job before the host returned: %+v", job)
	}
	host.CloseNow()
	for {
		if err := ctx.Err(); err != nil {
			t.Fatalf("first host did not disconnect: %v", err)
		}
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", viewer.Token, nil, 200, &devices)
		waiting := false
		for _, device := range devices {
			waiting = waiting || device.ID == hostID && device.Accepts
		}
		if !waiting {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	register("account/host", target, Device{
		ID: hostID, Platform: "windows", Name: "Manual host", Accepts: true,
	})
	if job := status(); job.Phase != "complete" {
		t.Fatalf("the upgraded host did not complete the update: %+v", job)
	}
	forcedPresence := register("account/presence", forced, Device{
		ID: forcedID, Platform: "windows", Name: "Opted-in host", AppVersion: "0.1.0",
		Protocol: controlProtocol, CanUpdate: true, AutoUpdate: true,
	})
	assertJoin(forcedID, "host_updating")
	if msg := next(forcedPresence, "device-update"); msg.Update == nil || !msg.Update.Forced {
		t.Fatalf("the force policy did not enqueue an opted-in update: %+v", msg.Update)
	}
}
