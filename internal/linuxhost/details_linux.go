// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
