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

func TestReportedDeviceDetailsThroughAccountPresence(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)
	phone := Device{ID: strings.Repeat("a", 32), Name: "Test phone", Platform: "ios", Details: &DeviceDetails{
		OSVersion: "iOS 26.1", MemoryBytes: 8 << 30, GPU: " Test Phone GPU ",
		CPU: strings.Repeat("x", 161), Network: "invalid\nvalue",
	}}
	mac := Device{ID: strings.Repeat("b", 32), Name: "Control Mac", Platform: "macos", Details: &DeviceDetails{
		OSVersion: "macOS 26.2", MemoryBytes: 24 << 30, CPU: "Test Mac CPU",
	}}
	legacy := Device{ID: strings.Repeat("c", 32), Name: "Old PC", Platform: "windows"}
	credentials := Credentials{User: "device-details@example.com", Password: "test password 001"}
	login := func(device Device) *LoginDevice {
		return &LoginDevice{ID: device.ID, Name: device.Name, Platform: device.Platform}
	}
	credentials.Device = login(phone)
	phoneSession := seedAccountSession(t, store, server.URL, credentials)
	var macSession, legacySession AccountSession
	credentials.Device = login(mac)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", credentials, 200, &macSession)
	credentials.Device = login(legacy)
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", credentials, 200, &legacySession)

	// Start the socket deadline after the test accounts are ready.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	connect := func(role string, session AccountSession, device Device) *websocket.Conn {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, session.Token)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		if err := Write(ctx, conn, Message{Kind: "register", Device: &device}); err != nil {
			t.Fatal(err)
		}
		if msg, err := Read(ctx, conn); err != nil || msg.Kind != "ready" {
			t.Fatalf("register %s: %s, %v", device.Name, msg.Kind, err)
		}
		return conn
	}
	list := func() map[string]Device {
		t.Helper()
		var devices []Device
		accountRequest(t, server.URL, "GET", "/api/account/devices", macSession.Token, nil, 200, &devices)
		byID := make(map[string]Device, len(devices))
		for _, device := range devices {
			byID[device.ID] = device
		}
		return byID
	}
	phonePresence := connect("account/presence", phoneSession, phone)
	macPresence := connect("account/presence", macSession, mac)
	legacyPresence := connect("account/presence", legacySession, legacy)

	// Starting and stopping a separate host channel must preserve the Mac's
	// report. It cannot replace the app presence report with its own payload.
	macHost := mac
	macHost.Accepts = true
	macHost.Details = &DeviceDetails{CPU: "Host payload"}
	host := connect("account/host", macSession, macHost)
	devices := list()
	wantPhone := DeviceDetails{OSVersion: "iOS 26.1", MemoryBytes: 8 << 30, GPU: "Test Phone GPU"}
	if got := devices[phone.ID]; !got.Online || got.Platform != "ios" || got.Details == nil || *got.Details != wantPhone {
		t.Fatalf("phone did not get its own partial report: %+v, details %+v", got, got.Details)
	}
	if got := devices[mac.ID]; !got.Accepts || got.Details == nil || *got.Details != *mac.Details {
		t.Fatalf("wrong Mac report while hosting: %+v, details %+v", got, got.Details)
	}
	if got := devices[legacy.ID]; !got.Online || got.Platform != "windows" || got.Details != nil {
		t.Fatalf("legacy device gained details it did not send: %+v", got)
	}
	host.CloseNow()
	phonePresence.CloseNow()
	waitFor := func(done func(map[string]Device) bool) map[string]Device {
		t.Helper()
		for {
			devices := list()
			if done(devices) {
				return devices
			}
			select {
			case <-ctx.Done():
				t.Fatal("presence cleanup timed out")
			case <-time.After(10 * time.Millisecond):
			}
		}
	}
	devices = waitFor(func(devices map[string]Device) bool {
		return !devices[phone.ID].Online && !devices[mac.ID].Accepts
	})
	if got := devices[phone.ID].Details; got == nil || *got != wantPhone {
		t.Fatalf("phone's offline details were lost: %+v", got)
	}
	if got := devices[mac.ID].Details; got == nil || *got != *mac.Details {
		t.Fatalf("host disconnect changed Mac details: %+v", got)
	}

	phone.Details = nil // A downgraded client has no hardware report.
	phonePresence = connect("account/presence", phoneSession, phone)
	if got := list()[phone.ID]; !got.Online || got.Platform != "ios" || got.Details != nil {
		t.Fatalf("stale report survived legacy reconnect: %+v", got)
	}
	phonePresence.CloseNow()
	macPresence.CloseNow()
	legacyPresence.CloseNow()
	waitFor(func(devices map[string]Device) bool {
		return !devices[phone.ID].Online && !devices[mac.ID].Online && !devices[legacy.ID].Online
	})
}
