// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

package devicetools

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"syscall"

	"github.com/wlynxg/anet"
)

type WakeInterface struct {
	Address string `json:"address"`
	MAC     string `json:"mac"`
}

func (w WakeInterface) Network() netip.Prefix {
	prefix, err := netip.ParsePrefix(w.Address)
	if err != nil || !prefix.Addr().Is4() || !prefix.Addr().IsPrivate() || prefix.Bits() > 30 {
		return netip.Prefix{}
	}
	minimum := map[byte]int{10: 8, 172: 12, 192: 16}[prefix.Addr().As4()[0]]
	if prefix.Bits() < minimum {
		return netip.Prefix{}
	}
	return prefix.Masked()
}

func (w WakeInterface) Valid() bool {
	mac, err := net.ParseMAC(w.MAC)
	return w.Network().IsValid() && err == nil && len(mac) == 6 && mac[0]&1 == 0 &&
		!slices.Equal(mac, net.HardwareAddr{0, 0, 0, 0, 0, 0})
}

func Interfaces() []WakeInterface {
	interfaces, _ := anet.Interfaces()
	list := make([]WakeInterface, 0)
	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagBroadcast == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addresses, _ := anet.InterfaceAddrsByInterface(&iface)
		for _, address := range addresses {
			info := WakeInterface{Address: address.String(), MAC: iface.HardwareAddr.String()}
			if info.Valid() && !slices.Contains(list, info) && len(list) < 12 {
				list = append(list, info)
			}
		}
	}
	return list
}

// OnSameNetwork checks both sides' IPv4 masks. An offline host with several
// adapters can be woken using any previously reported matching interface.
func OnSameNetwork(target, relay WakeInterface) bool {
	if !target.Valid() || !relay.Valid() {
		return false
	}
	a, _ := netip.ParsePrefix(target.Address)
	b, _ := netip.ParsePrefix(relay.Address)
	return a.Addr() != b.Addr() && a.Contains(b.Addr()) && b.Contains(a.Addr())
}

func magicPacket(mac net.HardwareAddr) []byte {
	packet := []byte{255, 255, 255, 255, 255, 255}
	for i := 0; i < 16; i++ {
		packet = append(packet, mac...)
	}
	return packet
}

// Wake sends one magic packet after checking both local interface masks.
func Wake(ctx context.Context, target WakeInterface) error {
	for _, relay := range Interfaces() {
		if !OnSameNetwork(target, relay) {
			continue
		}
		address, _ := netip.ParsePrefix(relay.Address)
		broadcast := address.Masked().Addr().As4()
		for bit := address.Bits(); bit < 32; bit++ {
			broadcast[bit/8] |= 1 << (7 - bit%8)
		}
		packet, _ := net.ParseMAC(target.MAC)
		dialer := net.Dialer{LocalAddr: &net.UDPAddr{IP: net.IP(address.Addr().AsSlice())},
			Control: func(_, _ string, raw syscall.RawConn) error { return enableBroadcast(raw) }}
		conn, err := dialer.DialContext(ctx, "udp4", netip.AddrPortFrom(netip.AddrFrom4(broadcast), 9).String())
		if err != nil {
			return err
		}
		defer conn.Close()
		_, err = conn.Write(magicPacket(packet))
		return err
	}
	return errors.New("当前设备与目标设备不在已知的同一局域网")
}

func powerCommand(goos, operation string) (string, []string, error) {
	if operation != "restart" && operation != "shutdown" {
		return "", nil, errors.New("invalid power operation")
	}
	switch goos {
	case "windows":
		root := os.Getenv("SystemRoot")
		if !filepath.IsAbs(root) {
			return "", nil, errors.New("Windows system directory is unavailable")
		}
		action := "/s"
		if operation == "restart" {
			action = "/r"
		}
		return filepath.Join(root, "System32", "shutdown.exe"), []string{action, "/t", "0"}, nil
	case "darwin":
		action := "shut down"
		if operation == "restart" {
			action = "restart"
		}
		return "/usr/bin/osascript", []string{"-e", `tell application "System Events" to ` + action}, nil
	case "linux":
		action := "poweroff"
		if operation == "restart" {
			action = "reboot"
		}
		systemctl := "/usr/bin/systemctl"
		if _, err := os.Stat(systemctl); err != nil {
			if _, err2 := os.Stat("/bin/systemctl"); err2 == nil {
				systemctl = "/bin/systemctl"
			}
		}
		return systemctl, []string{action}, nil
	}
	return "", nil, errors.New("power operation is unsupported on this platform")
}

type command struct {
	Operation string        `json:"operation"`
	Wake      WakeInterface `json:"wake,omitempty"`
}

// Run accepts only fixed desktop operations over the helper's local stdin.
func Run(ctx context.Context, in io.Reader, out io.Writer) error {
	var input command
	if err := json.NewDecoder(io.LimitReader(in, 1024)).Decode(&input); err != nil {
		return err
	}
	switch input.Operation {
	case "interfaces":
		return json.NewEncoder(out).Encode(Interfaces())
	case "wake":
		return Wake(ctx, input.Wake)
	case "restart", "shutdown":
		path, args, err := powerCommand(runtime.GOOS, input.Operation)
		if err != nil {
			return err
		}
		if output, err := exec.CommandContext(ctx, path, args...).CombinedOutput(); err != nil {
			if text := strings.TrimSpace(string(output)); text != "" {
				return errors.New(text)
			}
			return err
		}
		return nil
	}
	return errors.New("invalid device tool")
}
