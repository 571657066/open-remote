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

//go:build linux

package linuxhost

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
)

// ResolveGraphicalEnv ensures DISPLAY, XAUTHORITY, XDG_RUNTIME_DIR,
// DBUS_SESSION_BUS_ADDRESS and PULSE_SERVER are populated for the native X11
// worker when launched from a systemd user service or SSH shell.
func ResolveGraphicalEnv(base []string) []string {
	env := envSliceToMap(base)
	uid := os.Getuid()
	home, _ := os.UserHomeDir()

	if env["XDG_RUNTIME_DIR"] == "" {
		candidate := fmt.Sprintf("/run/user/%d", uid)
		if info, err := os.Stat(candidate); err == nil && info.IsDir() {
			env["XDG_RUNTIME_DIR"] = candidate
		}
	}
	runtimeDir := env["XDG_RUNTIME_DIR"]
	if env["DBUS_SESSION_BUS_ADDRESS"] == "" && runtimeDir != "" {
		bus := filepath.Join(runtimeDir, "bus")
		if _, err := os.Stat(bus); err == nil {
			env["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + bus
		}
	}
	if env["PULSE_SERVER"] == "" && runtimeDir != "" {
		pulse := filepath.Join(runtimeDir, "pulse", "native")
		if _, err := os.Stat(pulse); err == nil {
			env["PULSE_SERVER"] = "unix:" + pulse
		}
	}

	// Try importing DISPLAY / XAUTHORITY from the active systemd user manager if missing.
	if env["DISPLAY"] == "" || env["XAUTHORITY"] == "" {
		if imported := readSystemdUserEnv(); len(imported) > 0 {
			for _, k := range []string{"DISPLAY", "XAUTHORITY", "XDG_SESSION_TYPE", "XDG_CURRENT_DESKTOP"} {
				if env[k] == "" && imported[k] != "" {
					env[k] = imported[k]
				}
			}
		}
	}

	if env["DISPLAY"] == "" {
		if d := detectX11SocketDisplay(); d != "" {
			env["DISPLAY"] = d
		}
	}
	if env["XAUTHORITY"] == "" {
		for _, candidate := range candidateXauthority(runtimeDir, home) {
			if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
				env["XAUTHORITY"] = candidate
				break
			}
		}
	}
	return envMapToSlice(env)
}

func readSystemdUserEnv() map[string]string {
	out, err := exec.Command("systemctl", "--user", "show-environment").Output()
	if err != nil {
		return nil
	}
	res := make(map[string]string)
	for _, line := range strings.Split(string(out), "\n") {
		k, v, ok := strings.Cut(line, "=")
		if ok && k != "" {
			res[k] = v
		}
	}
	return res
}

func detectX11SocketDisplay() string {
	entries, err := os.ReadDir("/tmp/.X11-unix")
	if err != nil {
		return ""
	}
	var nums []string
	for _, e := range entries {
		name := e.Name()
		if rest, ok := strings.CutPrefix(name, "X"); ok && rest != "" {
			nums = append(nums, rest)
		}
	}
	sort.Strings(nums)
	if len(nums) > 0 {
		return ":" + nums[0]
	}
	return ""
}

func candidateXauthority(runtimeDir, home string) []string {
	var list []string
	if runtimeDir != "" {
		list = append(list, filepath.Join(runtimeDir, "gdm", "Xauthority"))
		if matches, err := filepath.Glob(filepath.Join(runtimeDir, "xauth_*")); err == nil {
			list = append(list, matches...)
		}
	}
	if home != "" {
		list = append(list, filepath.Join(home, ".Xauthority"))
	}
	return list
}

func envSliceToMap(in []string) map[string]string {
	out := make(map[string]string, len(in))
	for _, item := range in {
		if k, v, ok := strings.Cut(item, "="); ok {
			out[k] = v
		}
	}
	return out
}

func envMapToSlice(in map[string]string) []string {
	out := make([]string, 0, len(in))
	for k, v := range in {
		out = append(out, k+"="+v)
	}
	sort.Strings(out)
	return out
}
