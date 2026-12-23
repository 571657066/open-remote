// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package filetransfer_test

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/pepedd864/open-remote/internal/agent"
	"github.com/pepedd864/open-remote/internal/filetransfer"
	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pepedd864/open-remote/internal/signal"
	"github.com/pepedd864/open-remote/internal/turnrelay"
	"github.com/pepedd864/open-remote/internal/viewer"
)

func TestRunFilesHostAndClientEndToEnd(t *testing.T) {
	t.Run("direct", func(t *testing.T) { runFilesHostAndClient(t, false, false) })
	t.Run("server_relay", func(t *testing.T) { runFilesHostAndClient(t, true, false) })
	t.Run("requested_relay", func(t *testing.T) { runFilesHostAndClient(t, false, true) })
}

func runFilesHostAndClient(t *testing.T, serverRelayOnly, requestRelayOnly bool) {
	// Keep a hard bound on the whole scenario, but don't spend the download
	// deadline on account setup, desktop negotiation and a large upload.
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	secret := "0123456789abcdef0123456789abcdef"
	relay, err := turnrelay.Open(turnrelay.Config{
		Listen:        "127.0.0.1:0",
		RelayBind:     "127.0.0.1",
		PublicIP:      net.ParseIP("127.0.0.1"),
		MinPort:       49350,
		MaxPort:       49370,
		Secret:        secret,
		AllowLoopback: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer relay.Close()

	store, err := signal.OpenAccounts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	config := signal.ServerConfig{Accounts: store, RelayOnly: serverRelayOnly}
	relayOnly := serverRelayOnly || requestRelayOnly
	if relayOnly {
		config.IssueICE = func(expires time.Time) []signal.ICEServer {
			user, password := turnrelay.Credentials(secret, expires)
			return []signal.ICEServer{{
				URLs:     []string{"turn:" + relay.Addr.String() + "?transport=udp"},
				Username: user, Credential: password,
			}}
		}
	}
	srv := httptest.NewServer(signal.NewServer(config))
	defer srv.Close()

	hostDevice := signal.Device{ID: strings.Repeat("a", 32), Name: "Host", Platform: "macos", Accepts: true}
	clientDevice := signal.Device{ID: strings.Repeat("b", 32), Name: "Client", Platform: "windows"}
	credentials := signal.Credentials{User: "transfer@example.com", Password: "transfer-test123"}
	if err := store.Register(credentials); err != nil {
		t.Fatal(err)
	}
	login := func(device signal.Device) string {
		t.Helper()
		input := credentials
		input.Device = &signal.LoginDevice{ID: device.ID, Name: device.Name, Platform: device.Platform}
		body, err := json.Marshal(input)
		if err != nil {
			t.Fatal(err)
		}
		req, err := http.NewRequestWithContext(ctx, "POST", srv.URL+"/api/accounts/login", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		res, err := srv.Client().Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var session signal.AccountSession
		if res.StatusCode != 200 || json.NewDecoder(res.Body).Decode(&session) != nil || session.Token == "" {
			t.Fatalf("login failed for %s: %s", device.Name, res.Status)
		}
		return session.Token
	}
	hostToken := login(hostDevice)
	clientToken := login(clientDevice)

	verifyDesktopVideo, stopDesktop := startDesktop(t, ctx, srv.URL, hostDevice, hostToken, clientToken, clientDevice.ID, requestRelayOnly)

	hi, hw := io.Pipe()
	hr, ho := io.Pipe()
	ci, cw := io.Pipe()
	cr, co := io.Pipe()
	defer hw.Close()
	defer cw.Close()

	hostErr := make(chan error, 1)
	clientErr := make(chan error, 1)
	go func() {
		defer ho.Close()
		hostErr <- filetransfer.RunFilesHost(ctx, filetransfer.SessionConfig{Origin: srv.URL, IncludeLoopback: true, LoopbackOnly: true}, hi, ho)
	}()
	go func() {
		defer co.Close()
		clientErr <- filetransfer.RunFilesClient(ctx, filetransfer.SessionConfig{Origin: srv.URL, IncludeLoopback: true, LoopbackOnly: true}, ci, co)
	}()

	hostEvents := make(chan filetransfer.HostEvent, 32)
	go func() {
		s := bufio.NewScanner(hr)
		for s.Scan() {
			var ev filetransfer.HostEvent
			if json.Unmarshal(s.Bytes(), &ev) == nil {
				hostEvents <- ev
			}
		}
	}()
	clientEvents := make(chan filetransfer.ClientEvent, 128)
	go func() {
		s := bufio.NewScanner(cr)
		s.Buffer(make([]byte, 4096), 1<<20)
		for s.Scan() {
			var ev filetransfer.ClientEvent
			if json.Unmarshal(s.Bytes(), &ev) == nil {
				clientEvents <- ev
			}
		}
	}()

	sendJSON := func(w io.Writer, v any) {
		b, _ := json.Marshal(v)
		_, _ = w.Write(append(b, '\n'))
	}
	awaitHost := func(kind string) filetransfer.HostEvent {
		t.Helper()
		for {
			select {
			case ev := <-hostEvents:
				if ev.Kind == kind {
					return ev
				}
				if ev.Kind == "error" {
					t.Fatalf("host error waiting %s: %s", kind, ev.Error)
				}
			case <-ctx.Done():
				t.Fatalf("timeout waiting host %s", kind)
			}
		}
	}
	awaitClient := func(pred func(filetransfer.ClientEvent) bool, desc string) filetransfer.ClientEvent {
		t.Helper()
		idle := time.NewTimer(45 * time.Second)
		defer idle.Stop()
		var transferred int64
		for {
			select {
			case ev := <-clientEvents:
				if ev.Kind == "tasks" {
					var total int64
					for _, task := range ev.Tasks {
						if task.State == filetransfer.TaskStateFailed || task.State == filetransfer.TaskStateCancelled {
							t.Fatalf("task %s waiting for %s: %s", task.State, desc, task.Error)
						}
						total += task.TransferredBytes
					}
					if total > transferred {
						transferred = total
						idle.Reset(45 * time.Second)
					}
				}
				if pred(ev) {
					return ev
				}
				if ev.Kind == "state" && ev.State == "failed" {
					t.Fatalf("client failed waiting %s: %s", desc, ev.Error)
				}
			case <-idle.C:
				t.Fatalf("no progress waiting client %s, transferred %d bytes", desc, transferred)
			case <-ctx.Done():
				t.Fatalf("timeout waiting client %s, transferred %d bytes", desc, transferred)
			}
		}
	}

	// local_sys_info arrives immediately on startup before connecting.
	localSys := awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "local_sys_info" }, "local_sys_info")
	if localSys.Info == nil || localSys.Info.DefaultLocal == "" {
		t.Fatalf("missing local_sys_info: %+v", localSys)
	}

	// The data-only session connects while the same host is serving desktop.
	sendJSON(hw, filetransfer.HostRegistration{Token: hostToken, Device: hostDevice})
	awaitHost("ready")
	sendJSON(cw, filetransfer.ClientCommand{
		Kind: "connect", Token: clientToken, Source: clientDevice.ID,
		Target: hostDevice.ID, RelayOnly: requestRelayOnly,
	})
	req := awaitHost("request")
	if !req.Account || !req.Verified || req.Assist || req.Mode != signal.ModeFiles || req.Source != clientDevice.ID {
		t.Fatalf("files helper lost the verified device request: %+v", req)
	}
	sendJSON(hw, filetransfer.HostCommand{Kind: "approval", Mode: signal.ModeFiles})
	connected := awaitHost("connected")
	wantRoute := "direct"
	if relayOnly {
		wantRoute = "relay"
	}
	if connected.Route != wantRoute {
		t.Fatalf("got route %q, want %q", connected.Route, wantRoute)
	}
	route := awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "route" }, "selected ICE route")
	if route.Route != wantRoute || (relayOnly && (route.LocalCandidateType != "relay" || route.RemoteCandidateType != "relay")) {
		t.Fatalf("unexpected selected ICE pair: %+v", route)
	}

	awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "remote_sys_info" }, "remote_sys_info")
	verifyDesktopVideo()

	// Test local_list & remote_list & enqueue upload via JSON-Lines commands.
	localDir := t.TempDir()
	remoteDir := t.TempDir()
	payloadSize := 104 << 20
	if relayOnly {
		payloadSize = 32 << 20
	}
	payload := bytes.Repeat([]byte("end-to-end transfer"), payloadSize/19)
	srcFile := filepath.Join(localDir, "hello.txt")
	if err := os.WriteFile(srcFile, payload, 0644); err != nil {
		t.Fatal(err)
	}

	sendJSON(cw, filetransfer.ClientCommand{Kind: "remote_list", ReqID: "q1", Path: remoteDir})
	resp := awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "resp" && e.ReqID == "q1" }, "remote_list")
	if resp.Error != "" || resp.List == nil || !resp.List.Writable {
		t.Fatalf("remote_list unexpected: %+v", resp)
	}

	sendJSON(cw, filetransfer.ClientCommand{
		Kind:      "enqueue",
		ReqID:     "q2",
		Direction: filetransfer.TaskDirectionUpload,
		Items:     []filetransfer.EnqueueItem{{Path: srcFile}},
		DestDir:   remoteDir,
	})
	enqResp := awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "resp" && e.ReqID == "q2" }, "enqueue")
	if enqResp.Error != "" {
		t.Fatalf("enqueue error: %s", enqResp.Error)
	}

	awaitClient(func(e filetransfer.ClientEvent) bool {
		return e.Kind == "tasks" && len(e.Tasks) == 1 &&
			e.Tasks[0].State == filetransfer.TaskStateRunning && e.Tasks[0].TransferredBytes > 0
	}, "task started")
	stopDesktop()

	awaitClient(func(e filetransfer.ClientEvent) bool {
		return e.Kind == "tasks" && len(e.Tasks) == 1 && e.Tasks[0].State == filetransfer.TaskStateCompleted
	}, "task completed")

	got, err := os.ReadFile(filepath.Join(remoteDir, "hello.txt"))
	if err != nil || sha256.Sum256(got) != sha256.Sum256(payload) {
		t.Fatalf("uploaded file mismatch: %d bytes, err=%v", len(got), err)
	}

	downloadDir := t.TempDir()
	downloadPayload := payload[:2<<20]
	downloadSource := filepath.Join(remoteDir, "download.txt")
	if err := os.WriteFile(downloadSource, downloadPayload, 0644); err != nil {
		t.Fatal(err)
	}
	sendJSON(cw, filetransfer.ClientCommand{
		Kind:      "enqueue",
		ReqID:     "q3",
		Direction: filetransfer.TaskDirectionDownload,
		Items:     []filetransfer.EnqueueItem{{Path: downloadSource}},
		DestDir:   downloadDir,
	})
	download := awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "resp" && e.ReqID == "q3" }, "enqueue download")
	if download.Error != "" {
		t.Fatalf("enqueue download: %s", download.Error)
	}
	awaitClient(func(e filetransfer.ClientEvent) bool {
		return e.Kind == "tasks" && len(e.Tasks) == 2 && e.Tasks[1].State == filetransfer.TaskStateCompleted
	}, "download completed")
	got, err = os.ReadFile(filepath.Join(downloadDir, "download.txt"))
	if err != nil || sha256.Sum256(got) != sha256.Sum256(downloadPayload) {
		t.Fatalf("downloaded file mismatch: %d bytes, err=%v", len(got), err)
	}

	sendJSON(hw, filetransfer.HostCommand{Kind: "stop"})
	awaitClient(func(e filetransfer.ClientEvent) bool { return e.Kind == "state" && e.State == "ended" }, "files host ended")
	sendJSON(cw, filetransfer.ClientCommand{Kind: "stop"})
	if err := <-clientErr; err != nil {
		t.Fatalf("RunFilesClient returned error: %v", err)
	}
	if err := <-hostErr; err != nil {
		t.Fatalf("RunFilesHost returned error: %v", err)
	}
}

// Run the same desktop transport as the native app, with an injected H.264
// frame in place of OS screen capture.
func startDesktop(t *testing.T, ctx context.Context, origin string, host signal.Device, hostToken, clientToken, clientID string, relayOnly bool) (verifyFrame, stop func()) {
	t.Helper()
	hostIn, hostCommands := io.Pipe()
	hostEvents, hostOut := io.Pipe()
	viewerIn, viewerCommands := io.Pipe()
	viewerEvents, viewerOut := io.Pipe()
	t.Cleanup(func() {
		_ = hostCommands.Close()
		_ = hostEvents.Close()
		_ = viewerCommands.Close()
		_ = viewerEvents.Close()
	})
	hostDone, viewerDone := make(chan struct{}), make(chan error, 1)
	go func() {
		defer close(hostDone)
		defer hostOut.Close()
		_ = agent.Run(ctx, agent.Config{Origin: origin, Account: true, IncludeLoopback: true}, hostIn, hostOut)
	}()
	go func() {
		defer viewerOut.Close()
		viewerDone <- viewer.Run(ctx, origin, true, viewerIn, viewerOut)
	}()

	events := make(chan agent.Event, 8)
	go func() {
		defer close(events)
		scanner := bufio.NewScanner(hostEvents)
		for scanner.Scan() {
			var event agent.Event
			if json.Unmarshal(scanner.Bytes(), &event) == nil {
				switch event.Kind {
				case "ready", "error", "request", "connected":
					select {
					case events <- event:
					case <-ctx.Done():
						return
					}
				}
			}
		}
	}()
	frames := make(chan []byte, 1)
	go func() {
		for {
			frame, err := hostio.Read(viewerEvents)
			if err != nil {
				return
			}
			if frame.Kind == hostio.Video {
				select {
				case frames <- frame.Data:
				default:
				}
			}
		}
	}()
	waitHost := func(kind string) {
		t.Helper()
		select {
		case event, ok := <-events:
			if !ok || event.Kind != kind {
				t.Fatalf("desktop expected %s, got %+v", kind, event)
			}
			if kind == "request" && (!event.Account || !event.Verified || event.Assist || event.Mode != signal.ModeControl) {
				t.Fatalf("desktop helper lost the verified device request: %+v", event)
			}
		case err := <-viewerDone:
			t.Fatalf("desktop viewer exited while waiting for %s: %v", kind, err)
		case <-ctx.Done():
			t.Fatalf("desktop waiting for %s: %v", kind, ctx.Err())
		}
	}
	sendHost := func(value any) {
		t.Helper()
		body, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		if err := hostio.Write(hostCommands, hostio.Frame{Kind: hostio.Command, Data: body}); err != nil {
			t.Fatal(err)
		}
	}
	sendViewer := func(value viewer.Command) {
		t.Helper()
		if err := json.NewEncoder(viewerCommands).Encode(value); err != nil {
			t.Fatal(err)
		}
	}

	sendHost(agent.Registration{Device: host, Token: hostToken})
	waitHost("ready")
	sendViewer(viewer.Command{Kind: "connect", Token: clientToken, Source: clientID, Target: host.ID, Mode: signal.ModeControl, Profile: "balanced", RelayOnly: relayOnly})
	waitHost("request")
	sendHost(map[string]string{"mode": signal.ModeControl})
	waitHost("connected")

	return func() {
			frame := []byte{0, 0, 0, 1, 0x65, 0x11, 0x22, 0x33}
			if err := hostio.Write(hostCommands, hostio.Frame{Kind: hostio.Video, Data: frame}); err != nil {
				t.Fatal(err)
			}
			select {
			case got := <-frames:
				if !bytes.Contains(got, frame[4:]) {
					t.Fatal("desktop viewer received a different video payload")
				}
			case <-ctx.Done():
				t.Fatal("desktop viewer did not receive video")
			}
		}, func() {
			sendViewer(viewer.Command{Kind: "stop"})
			select {
			case err := <-viewerDone:
				if err != nil {
					t.Fatalf("desktop viewer stop: %v", err)
				}
			case <-ctx.Done():
				t.Fatal("desktop viewer did not stop")
			}
			select {
			case <-hostDone:
			case <-ctx.Done():
				t.Fatal("desktop host did not stop after the viewer closed")
			}
		}
}
