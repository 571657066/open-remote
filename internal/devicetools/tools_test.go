// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package devicetools

import (
	"bytes"
	"net"
	"path/filepath"
	"slices"
	"testing"
)

func TestWakeInterfacesAndMagicPacket(t *testing.T) {
	target := WakeInterface{"10.0.0.5/24", "02:00:00:00:00:05"}
	relay := WakeInterface{"10.0.0.10/24", "02:00:00:00:00:10"}
	if !OnSameNetwork(target, relay) {
		t.Fatal("matching LAN interfaces did not qualify")
	}
	for _, address := range []string{"127.0.0.1/8", "10.0.1.10/24", "10.0.0.5/24", "10.0.0.5/31", "10.0.0.10/7"} {
		if OnSameNetwork(target, WakeInterface{address, relay.MAC}) {
			t.Fatalf("accepted an invalid relay address %q", address)
		}
	}
	for _, mac := range []string{"00:00:00:00:00:00", "01:12:34:56:78:90", "ff:ff:ff:ff:ff:ff", "invalid"} {
		if (WakeInterface{relay.Address, mac}).Valid() {
			t.Fatalf("accepted non-unicast hardware address %q", mac)
		}
	}
	mac, _ := net.ParseMAC(target.MAC)
	packet := magicPacket(mac)
	if len(packet) != 102 || !bytes.Equal(packet[:6], bytes.Repeat([]byte{255}, 6)) ||
		!bytes.Equal(packet[6:], bytes.Repeat(mac, 16)) {
		t.Fatalf("invalid magic packet length or contents: %d bytes", len(packet))
	}
}

func TestPowerCommandsAreFixed(t *testing.T) {
	system := t.TempDir()
	t.Setenv("SystemRoot", system)
	for operation, windowsArgs := range map[string][]string{
		"restart":  {"/r", "/t", "0"},
		"shutdown": {"/s", "/t", "0"},
	} {
		path, args, err := powerCommand("windows", operation)
		if err != nil || path != filepath.Join(system, "System32", "shutdown.exe") || !slices.Equal(args, windowsArgs) {
			t.Fatalf("incorrect command for %s: %s %v %v", operation, path, args, err)
		}
	}
	path, args, err := powerCommand("darwin", "restart")
	if err != nil || path != "/usr/bin/osascript" || !slices.Equal(args, []string{"-e", `tell application "System Events" to restart`}) {
		t.Fatalf("incorrect macOS restart: %s %v %v", path, args, err)
	}
	for operation, wantArg := range map[string]string{"restart": "reboot", "shutdown": "poweroff"} {
		path, args, err := powerCommand("linux", operation)
		if err != nil || (path != "/usr/bin/systemctl" && path != "/bin/systemctl") || !slices.Equal(args, []string{wantArg}) {
			t.Fatalf("incorrect Linux %s: %s %v %v", operation, path, args, err)
		}
	}
	for _, operation := range []string{"lock", "restart; whoami", ""} {
		if _, _, err := powerCommand("darwin", operation); err == nil {
			t.Fatalf("accepted unsupported operation %q", operation)
		}
	}
}
