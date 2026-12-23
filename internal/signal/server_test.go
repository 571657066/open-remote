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
)

func TestDeniedPairCodeCannotBeReused(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	calls := make(chan struct{}, 2)
	server := httptest.NewServer(NewServer(ServerConfig{IssueICE: func(time.Time) []ICEServer { calls <- struct{}{}; return nil }}))
	defer server.Close()
	host, err := Dial(ctx, server.URL, "host")
	if err != nil {
		t.Fatal(err)
	}
	defer host.CloseNow()
	ready, err := Read(ctx, host)
	if err != nil || len(ready.Code) != 10 {
		t.Fatalf("missing code: %v", err)
	}
	first, err := Dial(ctx, server.URL, "controller")
	if err != nil {
		t.Fatal(err)
	}
	defer first.CloseNow()
	if err := Write(ctx, first, Message{Kind: "join", Code: ready.Code, Mode: ModeControl}); err != nil {
		t.Fatal(err)
	}
	if request, err := Read(ctx, host); err != nil || request.Kind != "request" {
		t.Fatalf("missing request: %v", err)
	}
	if response, err := Read(ctx, first); err != nil || response.Kind != "waiting" {
		t.Fatalf("missing wait: %v", err)
	}
	if err := Write(ctx, host, Message{Kind: "approval", Mode: "deny"}); err != nil {
		t.Fatal(err)
	}
	if response, err := Read(ctx, first); err != nil || response.Kind != "error" {
		t.Fatalf("denied client got %s: %v", response.Kind, err)
	}
	second, err := Dial(ctx, server.URL, "controller")
	if err != nil {
		t.Fatal(err)
	}
	defer second.CloseNow()
	if err := Write(ctx, second, Message{Kind: "join", Code: ready.Code, Mode: ModeControl}); err != nil {
		t.Fatal(err)
	}
	if response, err := Read(ctx, second); err != nil || response.Kind != "error" {
		t.Fatalf("duplicate code got %s: %v", response.Kind, err)
	}
	select {
	case <-calls:
		t.Fatal("denied connection issued TURN credentials")
	default:
	}
}

func TestControllerRejectsCrossOrigin(t *testing.T) {
	server := httptest.NewServer(NewServer(ServerConfig{}))
	defer server.Close()
	endpoint := "ws" + strings.TrimPrefix(server.URL, "http") + "/api/controller"
	conn, r, err := websocket.Dial(context.Background(), endpoint, &websocket.DialOptions{HTTPHeader: http.Header{"Origin": []string{"https://unrelated.example"}}})
	if conn != nil {
		conn.CloseNow()
	}
	if err == nil || r == nil || r.StatusCode != http.StatusForbidden {
		t.Fatalf("cross-origin result: %v", err)
	}
}

func TestViewFilesAreSeparateFromControlAndClipboard(t *testing.T) {
	for _, tc := range []struct {
		name, request, approval    string
		files, clipboard, accepted bool
	}{
		{"legacy_view_without_files", ModeView, ModeView, false, false, true},
		{"view_with_files", ModeView, ModeView, true, false, true},
		{"control_downgraded_to_view_with_files", ModeControl, ModeView, true, false, true},
		{"view_clipboard_rejected", ModeView, ModeView, true, true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			srv := httptest.NewServer(NewServer(ServerConfig{MaxSession: time.Minute}))
			defer srv.Close()
			host, e := Dial(ctx, srv.URL, "host")
			if e != nil {
				t.Fatal(e)
			}
			defer host.CloseNow()
			ready, e := Read(ctx, host)
			if e != nil {
				t.Fatal(e)
			}
			viewer, e := Dial(ctx, srv.URL, "controller")
			if e != nil {
				t.Fatal(e)
			}
			defer viewer.CloseNow()
			if e = Write(ctx, viewer, Message{Kind: "join", Code: ready.Code, Mode: tc.request}); e != nil {
				t.Fatal(e)
			}
			if req, e := Read(ctx, host); e != nil || req.Kind != "request" {
				t.Fatalf("request %+v %v", req, e)
			}
			if wait, e := Read(ctx, viewer); e != nil || wait.Kind != "waiting" {
				t.Fatalf("waiting %+v %v", wait, e)
			}
			if e = Write(ctx, host, Message{Kind: "approval", Mode: tc.approval, Files: tc.files, Clipboard: tc.clipboard}); e != nil {
				t.Fatal(e)
			}
			response, e := Read(ctx, viewer)
			if e != nil {
				t.Fatal(e)
			}
			if !tc.accepted {
				if response.Kind != "error" {
					t.Fatalf("invalid clipboard accepted %+v", response)
				}
				return
			}
			if response.Kind != "accepted" || response.Mode != ModeView || response.Files != tc.files || response.Clipboard {
				t.Fatalf("bad permissions %+v", response)
			}
		})
	}
}

func TestViewerCanRequireRelayForAnApprovedSession(t *testing.T) {
	for _, hasTurn := range []bool{false, true} {
		name := "no TURN"
		if hasTurn {
			name = "TURN available"
		}
		t.Run(name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			server := httptest.NewServer(NewServer(ServerConfig{IssueICE: func(time.Time) []ICEServer {
				if !hasTurn {
					return []ICEServer{{URLs: []string{"stun:127.0.0.1:3478"}}}
				}
				return []ICEServer{{URLs: []string{"turn:127.0.0.1:3478?transport=udp"}, Username: "viewer", Credential: "test"}}
			}}))
			defer server.Close()
			host, err := Dial(ctx, server.URL, "host")
			if err != nil {
				t.Fatal(err)
			}
			defer host.CloseNow()
			ready, err := Read(ctx, host)
			if err != nil {
				t.Fatal(err)
			}
			viewer, err := Dial(ctx, server.URL, "controller")
			if err != nil {
				t.Fatal(err)
			}
			defer viewer.CloseNow()
			if err = Write(ctx, viewer, Message{Kind: "join", Code: ready.Code, Mode: ModeControl, RelayOnly: true}); err != nil {
				t.Fatal(err)
			}
			if response, err := Read(ctx, viewer); err != nil || response.Kind != "waiting" {
				t.Fatalf("waiting: %#v, %v", response, err)
			}
			if response, err := Read(ctx, host); err != nil || response.Kind != "request" {
				t.Fatalf("request: %#v, %v", response, err)
			}
			if err = Write(ctx, host, Message{Kind: "approval", Mode: ModeControl}); err != nil {
				t.Fatal(err)
			}
			for _, peer := range []*websocket.Conn{host, viewer} {
				response, err := Read(ctx, peer)
				if err != nil {
					t.Fatal(err)
				}
				if hasTurn && (response.Kind != "accepted" || !response.RelayOnly) {
					t.Fatalf("wanted relay-only: %#v", response)
				}
				if !hasTurn && response.Kind != "error" {
					t.Fatalf("missing TURN was not rejected: %#v", response)
				}
			}
		})
	}
}
