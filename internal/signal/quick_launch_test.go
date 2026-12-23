// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

import (
	"bytes"
	"context"
	"encoding/base64"
	"image"
	"image/color"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

func testIconPNGBase64(t *testing.T, c color.RGBA) (string, []byte) {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for y := 0; y < 16; y++ {
		for x := 0; x < 16; x++ {
			img.Set(x, y, c)
		}
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatal(err)
	}
	raw := buf.Bytes()
	return base64.StdEncoding.EncodeToString(raw), raw
}

func TestQuickLaunchLifecycleAndIsolation(t *testing.T) {
	store := accountsForTest(t)
	handler := NewServer(ServerConfig{Accounts: store})
	var handlers sync.WaitGroup
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handlers.Add(1)
		defer handlers.Done()
		handler.ServeHTTP(w, r)
	}))
	defer func() {
		srv.Close()
		// Close waits for HTTP requests; upgraded WebSocket handlers can
		// still be writing the device's last-seen timestamp.
		handlers.Wait()
	}()

	creds := Credentials{User: "ql@example.com", Password: "test password 001"}
	winSess := seedAccountSession(t, store, srv.URL, creds)
	var macSess, outsider AccountSession
	accountRequest(t, srv.URL, "POST", "/api/accounts/login", "", creds, 200, &macSess)
	outsider = seedAccountSession(t, store, srv.URL, Credentials{User: "other@example.com", Password: creds.Password})

	winID := strings.Repeat("1", 32)
	macID := strings.Repeat("2", 32)
	winDev := Device{ID: winID, Name: "WIN-PC", Platform: "windows", Accepts: true}
	macDev := Device{ID: macID, Name: "Demo Mac", Platform: "macos", Accepts: false}

	// Start the socket deadline after the test accounts are ready.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	// Register controller presence for Mac.
	macPres, err := DialAuthorized(ctx, srv.URL, "account/presence", macSess.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer macPres.CloseNow()
	if err := Write(ctx, macPres, Message{Kind: "register", Device: &macDev}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, macPres); err != nil || msg.Kind != "ready" {
		t.Fatalf("mac presence ready: %+v %v", msg, err)
	}

	// Register presence + host for Windows (online & accepts=true).
	winPresDev := winDev
	winPresDev.Accepts = false
	winPres, err := DialAuthorized(ctx, srv.URL, "account/presence", winSess.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer winPres.CloseNow()
	if err := Write(ctx, winPres, Message{Kind: "register", Device: &winPresDev}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, winPres); err != nil || msg.Kind != "ready" {
		t.Fatalf("win presence ready: %+v %v", msg, err)
	}

	// Before host registers Accepts:true, listing apps returns 409.
	accountRequest(t, srv.URL, "GET", "/api/account/devices/"+winID+"/apps", macSess.Token, nil, 409, nil)

	winHost, err := DialAuthorized(ctx, srv.URL, "account/host", winSess.Token)
	if err != nil {
		t.Fatal(err)
	}
	defer winHost.CloseNow()
	if err := Write(ctx, winHost, Message{Kind: "register", Device: &winDev}); err != nil {
		t.Fatal(err)
	}
	if msg, err := Read(ctx, winHost); err != nil || msg.Kind != "ready" {
		t.Fatalf("win host ready: %+v %v", msg, err)
	}

	icon1B64, icon1Raw := testIconPNGBase64(t, color.RGBA{R: 255, A: 255})
	icon2B64, _ := testIconPNGBase64(t, color.RGBA{G: 200, B: 255, A: 255})

	// Simulate Windows host responding to list-apps push over presence WS.
	scanDone := make(chan error, 1)
	go func() {
		for {
			msg, err := Read(ctx, winPres)
			if err != nil {
				scanDone <- err
				return
			}
			if msg.Kind == "list-apps" {
				body := map[string]any{
					"requestId": msg.RequestID,
					"apps": []map[string]any{
						{"appId": "win:0123456789abcdef", "name": "FanControl", "iconPng": icon1B64},
						{"appId": "win:fedcba9876543210", "name": "LocalSend", "iconPng": icon2B64},
						{"appId": "bad:path", "name": "Invalid", "iconPng": "not-png"},
					},
				}
				accountRequest(t, srv.URL, "POST", "/api/account/devices/"+winID+"/apps/catalog", winSess.Token, body, 204, nil)
				scanDone <- nil
				return
			}
		}
	}()

	var appsResp struct {
		Apps []CatalogApp `json:"apps"`
	}
	accountRequest(t, srv.URL, "GET", "/api/account/devices/"+winID+"/apps", macSess.Token, nil, 200, &appsResp)
	if err := <-scanDone; err != nil {
		t.Fatal(err)
	}
	if len(appsResp.Apps) != 2 || appsResp.Apps[0].Name != "FanControl" || appsResp.Apps[0].IconHash == "" {
		t.Fatalf("unexpected catalog apps: %+v", appsResp.Apps)
	}

	// Outsider cannot read apps or quick-launch.
	accountRequest(t, srv.URL, "GET", "/api/account/devices/"+winID+"/apps", outsider.Token, nil, 404, nil)
	accountRequest(t, srv.URL, "GET", "/api/account/devices/"+winID+"/quick-launch", outsider.Token, nil, 404, nil)

	// Pin FanControl using iconHash from cached catalog (without re-uploading iconPng).
	putReq := map[string]any{
		"items": []map[string]any{
			{
				"appId":    appsResp.Apps[0].AppID,
				"name":     appsResp.Apps[0].Name,
				"iconHash": appsResp.Apps[0].IconHash,
			},
		},
	}
	var putResp struct {
		Items   []QuickLaunchApp `json:"items"`
		Version string           `json:"version"`
	}
	accountRequest(t, srv.URL, "PUT", "/api/account/devices/"+winID+"/quick-launch", macSess.Token, putReq, 200, &putResp)
	if len(putResp.Items) != 1 || putResp.Items[0].IconHash != appsResp.Apps[0].IconHash || putResp.Version == "" {
		t.Fatalf("unexpected quick-launch put response: %+v", putResp)
	}
	// Stale controllers cannot silently overwrite a newer list.
	shortcutPath := "/api/account/devices/" + winID + "/quick-launch"
	accountRequest(t, srv.URL, "PUT", shortcutPath, winSess.Token,
		map[string]any{"version": "", "items": []any{}}, 409, nil)
	accountRequest(t, srv.URL, "PUT", shortcutPath, macSess.Token, map[string]any{
		"version": putResp.Version,
		"items":   []map[string]string{{"appId": "win:9999999999999999"}},
	}, 422, nil)

	// Verify persisted list and Device.QuickLaunch version stamp.
	var listResp struct {
		Items   []QuickLaunchApp `json:"items"`
		Version string           `json:"version"`
	}
	accountRequest(t, srv.URL, "GET", shortcutPath, winSess.Token, nil, 200, &listResp)
	if len(listResp.Items) != 1 || listResp.Items[0].AppID != "win:0123456789abcdef" || listResp.Version != putResp.Version {
		t.Fatalf("unexpected quick-launch list: %+v", listResp)
	}

	var devices []Device
	accountRequest(t, srv.URL, "GET", "/api/account/devices", macSess.Token, nil, 200, &devices)
	var winListed *Device
	for i := range devices {
		if devices[i].ID == winID {
			winListed = &devices[i]
		}
	}
	if winListed == nil || winListed.QuickLaunch != listResp.Version {
		t.Fatalf("missing quickLaunch version on device: %+v", devices)
	}

	// Fetch icon PNG and verify bytes match.
	req, _ := http.NewRequest("GET", srv.URL+"/api/account/devices/"+winID+"/quick-launch/icons/"+putResp.Items[0].IconHash, nil)
	req.Header.Set("Authorization", "Bearer "+macSess.Token)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	gotIcon, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || !bytes.Equal(gotIcon, icon1Raw) {
		t.Fatalf("icon mismatch: status=%d len=%d want=%d", resp.StatusCode, len(gotIcon), len(icon1Raw))
	}

	// Delete item and verify orphaned icon file is pruned.
	accountRequest(t, srv.URL, "DELETE", "/api/account/devices/"+winID+"/quick-launch/"+appsResp.Apps[0].AppID, macSess.Token, nil, 204, nil)
	if _, err := os.Stat(store.quickLaunchIconPath(creds.User, winID, putResp.Items[0].IconHash)); !os.IsNotExist(err) {
		t.Fatalf("expected orphaned icon removed, err=%v", err)
	}
}
