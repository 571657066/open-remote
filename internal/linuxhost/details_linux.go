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
	"runtime"
	"strconv"
	"strings"

	"github.com/pepedd864/open-remote/internal/devicetools"
	sigproto "github.com/pepedd864/open-remote/internal/signal/proto"
)

func CollectDetails() *sigproto.DeviceDetails {
	d := &sigproto.DeviceDetails{}
	if raw, err := os.ReadFile("/etc/os-release"); err == nil {
		for _, line := range strings.Split(string(raw), "\n") {
			if val, ok := strings.CutPrefix(strings.TrimSpace(line), "PRETTY_NAME="); ok {
				d.OSVersion = strings.Trim(val, `"`)
				break
			}
		}
	}
	if raw, err := os.ReadFile("/proc/cpuinfo"); err == nil {
		for _, line := range strings.Split(string(raw), "\n") {
			if val, ok := strings.CutPrefix(line, "model name"); ok {
				if _, after, ok := strings.Cut(val, ":"); ok {
					model := strings.TrimSpace(after)
					if model != "" {
						d.CPU = fmt.Sprintf("%s (%d cores)", model, runtime.NumCPU())
						break
					}
				}
			}
		}
	}
	if raw, err := os.ReadFile("/proc/meminfo"); err == nil {
		for _, line := range strings.Split(string(raw), "\n") {
			if val, ok := strings.CutPrefix(line, "MemTotal:"); ok {
				fields := strings.Fields(val)
				if len(fields) >= 1 {
					if kb, err := strconv.ParseInt(fields[0], 10, 64); err == nil && kb > 0 {
						d.MemoryBytes = kb * 1024
						break
					}
				}
			}
		}
	}
	if out, err := exec.Command("lspci").Output(); err == nil {
		for _, line := range strings.Split(string(out), "\n") {
			if strings.Contains(line, "VGA compatible controller:") ||
				strings.Contains(line, "3D controller:") ||
				strings.Contains(line, "Display controller:") {
				if _, after, ok := strings.Cut(line, ": "); ok {
					d.GPU = strings.TrimSpace(after)
					break
				}
			}
		}
	}
	if ifaces := devicetools.Interfaces(); len(ifaces) > 0 {
		d.Network = ifaces[0].Address
	}
	return d
}
