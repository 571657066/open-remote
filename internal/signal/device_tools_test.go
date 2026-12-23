// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/pepedd864/open-remote/internal/devicetools"
)

func TestAccountToolsRouteAndForward(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	const password = "testpassword"
	owner := Credentials{User: "tools@example.com", Password: password}
	deviceA := &LoginDevice{ID: strings.Repeat("a", 32), Name: "Controller Mac", Platform: "macos"}
	deviceB := &LoginDevice{ID: strings.Repeat("b", 32), Name: "Target PC", Platform: "windows"}
	owner.Device = deviceA
	viewer := seedAccountSession(t, store, server.URL, owner)
	owner.Device = deviceB
	var target AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", owner, 200, &target)
	foreign := seedAccountSession(t, store, server.URL, Credentials{
		User: "outsider@example.com", Password: password,
		Device: &LoginDevice{ID: strings.Repeat("c", 32), Name: "Other PC", Platform: "windows"},
	})
	// Start the socket deadline after the test accounts are ready.
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	readMessage := func(conn *websocket.Conn, kind string) Message {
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
				t.Fatalf("expected %s, got %s (%s)", kind, msg.Kind, msg.Error)
			}
		}
	}
	register := func(role string, session AccountSession, device Device) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, session.Token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		if err := Write(ctx, conn, Message{Kind: "register", Device: &device}); err != nil {
			t.Fatal(err)
		}
		readMessage(conn, "ready")
		return conn
	}
	presenceA := register("account/presence", viewer, Device{
		ID: deviceA.ID, Platform: deviceA.Platform, Name: deviceA.Name, Tools: true,
		WakeInterfaces: []devicetools.WakeInterface{{Address: "10.0.0.2/24", MAC: "02:00:00:00:00:02"}},
	})
	nicB := devicetools.WakeInterface{Address: "10.0.0.3/24", MAC: "02:00:00:00:00:03"}
	presenceB := register("account/presence", target, Device{
		ID: deviceB.ID, Platform: deviceB.Platform, Name: deviceB.Name, Tools: true,
		WakeInterfaces: []devicetools.WakeInterface{nicB},
	})
	controlB := register("account/host", target, Device{
		ID: deviceB.ID, Platform: deviceB.Platform, Name: deviceB.Name, Accepts: true,
	})
	path := "/api/account/devices/" + deviceB.ID + "/tools"
	list := func() Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", viewer.Token, nil, 200, &devices)
		for _, d := range devices {
			if d.ID == deviceB.ID {
				return d
			}
		}
		t.Fatal("missing target device")
		return Device{}
	}
	if d := list(); !d.Tools || d.CanWake || len(d.WakeInterfaces) != 0 {
		t.Fatalf("wrong online capabilities: %+v", d)
	}
	accountRequest(t, server.URL, "POST", path, foreign.Token, map[string]any{"operation": "shutdown"}, 404, nil)
	accountRequest(t, server.URL, "POST", path, viewer.Token, map[string]any{"operation": "map", "port": 99999}, 400, nil)
	accountRequest(t, server.URL, "POST", path, viewer.Token, map[string]any{"operation": "map", "port": 8080, "host": "192.0.2.1"}, 400, nil)
	accountRequest(t, server.URL, "POST", path, viewer.Token, map[string]any{"operation": "wake"}, 409, nil)

	type result struct {
		status int
		body   []byte
		err    error
	}
	request := func(payload string) <-chan result {
		t.Helper()
		ch := make(chan result, 1)
		go func() {
			req, err := http.NewRequestWithContext(ctx, "POST", server.URL+path, strings.NewReader(payload))
			if err != nil {
				ch <- result{err: err}
				return
			}
			req.Header.Set("Authorization", "Bearer "+viewer.Token)
			resp, err := http.DefaultClient.Do(req)
			if err != nil {
				ch <- result{err: err}
				return
			}
			defer resp.Body.Close()
			body, err := io.ReadAll(resp.Body)
			ch <- result{resp.StatusCode, body, err}
		}()
		return ch
	}
	answer := func(event *toolEvent, owner AccountSession, stage string, want int) {
		t.Helper()
		accountRequest(t, server.URL, "PUT", "/api/account/tools/requests/"+event.ID, owner.Token,
			map[string]string{"stage": stage}, want, nil)
	}
	awaitResult := func(ch <-chan result, want int) []byte {
		t.Helper()
		select {
		case got := <-ch:
			if got.err != nil || got.status != want {
				t.Fatalf("tool HTTP response %d, expected %d: %q (%v)", got.status, want, got.body, got.err)
			}
			return got.body
		case <-ctx.Done():
			t.Fatal("tool request timed out")
		}
		return nil
	}
	for op, stage := range map[string]string{"shutdown": "deny", "restart": "done"} {
		ch := request(`{"operation":"` + op + `"}`)
		tool := readMessage(presenceB, "device-tool").Tool
		if tool == nil || tool.Operation != op || tool.From == nil || tool.From.Name != deviceA.Name {
			t.Fatalf("invalid power request: %+v", tool)
		}
		answer(tool, viewer, "allow", 410)
		answer(tool, target, "done", 409)
		if stage == "done" {
			answer(tool, target, "allow", 204)
			answer(tool, target, "allow", 409)
			answer(tool, target, "done", 204)
			awaitResult(ch, 204)
		} else {
			answer(tool, target, "deny", 204)
			awaitResult(ch, 403)
		}
	}

	ch := request(`{"operation":"map","port":8080}`)
	tool := readMessage(presenceB, "device-tool").Tool
	if tool == nil || tool.Operation != "map" || tool.Port != 8080 {
		t.Fatalf("wrong mapping approval: %+v", tool)
	}
	answer(tool, target, "allow", 204)
	answer(tool, target, "done", 204)
	var lease struct{ ID string }
	if err := json.Unmarshal(awaitResult(ch, 201), &lease); err != nil || !deviceRule.MatchString(lease.ID) {
		t.Fatalf("invalid tunnel ticket: %+v (%v)", lease, err)
	}

	connect := func(route, token string) (*websocket.Conn, error) {
		header := make(http.Header)
		header.Set("Authorization", "Bearer "+token)
		conn, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(server.URL, "http")+route,
			&websocket.DialOptions{HTTPHeader: header})
		if conn != nil {
			t.Cleanup(func() { conn.CloseNow() })
		}
		return conn, err
	}
	tunnelPath := "/api/account/tools/tunnels/" + lease.ID
	if _, err := connect(tunnelPath, foreign.Token); err == nil {
		t.Fatal("another account could open the tunnel")
	}
	a, err := connect(tunnelPath, viewer.Token)
	if err != nil {
		t.Fatal(err)
	}
	stream := readMessage(presenceB, "device-tool").Tool
	if stream == nil || stream.Operation != "stream" || stream.Tunnel != lease.ID || stream.Port != tool.Port {
		t.Fatalf("wrong tunnel stream: %+v", stream)
	}
	streamPath := "/api/account/tools/streams/" + stream.ID
	if _, err := connect(streamPath, viewer.Token); err == nil {
		t.Fatal("requester could claim the target end of the tunnel")
	}
	z, err := connect(streamPath, target.Token)
	if err != nil {
		t.Fatal(err)
	}
	readFrame := func(conn *websocket.Conn, kind websocket.MessageType, want []byte) {
		t.Helper()
		k, got, err := conn.Read(ctx)
		if err != nil || k != kind || !bytes.Equal(got, want) {
			t.Fatalf("incorrect relayed frame: %d %q (%v)", k, got, err)
		}
	}
	writeFrame := func(conn *websocket.Conn, kind websocket.MessageType, body []byte) {
		t.Helper()
		if err := conn.Write(ctx, kind, body); err != nil {
			t.Fatal(err)
		}
	}
	readFrame(a, websocket.MessageText, []byte("ready"))
	readFrame(z, websocket.MessageText, []byte("ready"))
	writeFrame(a, websocket.MessageBinary, []byte{1, 0, 255})
	writeFrame(a, websocket.MessageText, []byte("eof"))
	readFrame(z, websocket.MessageBinary, []byte{1, 0, 255})
	readFrame(z, websocket.MessageText, []byte("eof"))
	writeFrame(z, websocket.MessageBinary, []byte("local service reply"))
	readFrame(a, websocket.MessageBinary, []byte("local service reply"))
	accountRequest(t, server.URL, "DELETE", tunnelPath, viewer.Token, nil, 204, nil)
	if _, err := connect(tunnelPath, viewer.Token); err == nil {
		t.Fatal("closed tunnel accepted a new connection")
	}

	presenceB.CloseNow()
	controlB.CloseNow()
	for d := list(); d.Online || !d.CanWake; d = list() {
		select {
		case <-ctx.Done():
			t.Fatal("offline target did not become eligible for LAN wake")
		case <-time.After(10 * time.Millisecond):
		}
	}
	ch = request(`{"operation":"wake"}`)
	wake := readMessage(presenceA, "device-tool").Tool
	if wake == nil || wake.Operation != "wake" || wake.Wake == nil || *wake.Wake != nicB {
		t.Fatalf("wrong LAN wake request: %+v", wake)
	}
	answer(wake, viewer, "allow", 204)
	answer(wake, viewer, "done", 204)
	awaitResult(ch, 204) // The test relay acknowledges without broadcasting on the user's LAN.
	presenceA.CloseNow()
	for b := list(); b.CanWake; b = list() {
		select {
		case <-ctx.Done():
			t.Fatal("wake remained enabled with no online relay")
		case <-time.After(10 * time.Millisecond):
		}
	}
}
