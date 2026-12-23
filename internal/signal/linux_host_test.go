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

	"github.com/pepedd864/open-remote/internal/devicetools"
)

func TestLinuxHostPresenceToolsFilesAndTerminal(t *testing.T) {
	store := accountsForTest(t)
	server := accountSocketServer(t, store)

	const password = "linux-pass-123"
	linuxDev := &LoginDevice{
		ID:       strings.Repeat("1", 32),
		Name:     "Ubuntu 24.04 X11",
		Platform: "linux",
	}
	macDev := &LoginDevice{
		ID:       strings.Repeat("2", 32),
		Name:     "Controller Mac",
		Platform: "macos",
	}

	linuxSess := seedAccountSession(t, store, server.URL, Credentials{
		User:     "linux-host@example.com",
		Password: password,
		Device:   linuxDev,
	})
	var macSess AccountSession
	accountRequest(t, server.URL, "POST", "/api/accounts/login", "", Credentials{
		User:     "linux-host@example.com",
		Password: password,
		Device:   macDev,
	}, 200, &macSess)

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	register := func(role, token string, dev Device) {
		t.Helper()
		conn, err := DialAuthorized(ctx, server.URL, role, token)
		if err != nil {
			t.Fatalf("dial %s: %v", role, err)
		}
		t.Cleanup(func() { conn.CloseNow() })
		if err := Write(ctx, conn, Message{Kind: "register", Device: &dev}); err != nil {
			t.Fatalf("register %s: %v", role, err)
		}
		for {
			msg, err := Read(ctx, conn)
			if err != nil {
				t.Fatalf("read %s ready: %v", role, err)
			}
			if msg.Kind == "ready" {
				return
			}
			if msg.Kind != "devices" {
				t.Fatalf("register %s failed: %s (%s)", role, msg.Kind, msg.Error)
			}
		}
	}

	// 1. Account presence with Tools + WakeInterfaces must succeed for linux.
	register("account/presence", linuxSess.Token, Device{
		ID:             linuxDev.ID,
		Name:           linuxDev.Name,
		Platform:       "linux",
		Accepts:        false,
		Tools:          true,
		WakeInterfaces: []devicetools.WakeInterface{{Address: "10.0.0.20/24", MAC: "02:00:00:00:00:20"}},
	})
	// 2. Desktop host registration must succeed for linux.
	register("account/host", linuxSess.Token, Device{
		ID:       linuxDev.ID,
		Name:     linuxDev.Name,
		Platform: "linux",
		Accepts:  true,
	})
	// 3. Files host registration must succeed for linux.
	register("account/files", linuxSess.Token, Device{
		ID:       linuxDev.ID,
		Name:     linuxDev.Name,
		Platform: "linux",
		Accepts:  true,
	})
	// 4. Terminal (PTY) host registration must succeed for linux.
	register("account/terminal", linuxSess.Token, Device{
		ID:       linuxDev.ID,
		Name:     linuxDev.Name,
		Platform: "linux",
		Accepts:  true,
	})

	var devices []Device
	accountRequest(t, server.URL, "GET", "/api/account/devices", macSess.Token, nil, 200, &devices)

	var found *Device
	for i := range devices {
		if devices[i].ID == linuxDev.ID {
			found = &devices[i]
			break
		}
	}
	if found == nil {
		t.Fatalf("linux device missing from account device list: %+v", devices)
	}
	if found.Platform != "linux" || !found.Online || !found.Accepts || !found.Tools || !found.FilesOnline {
		t.Fatalf("unexpected linux device capabilities: %+v", *found)
	}
}
