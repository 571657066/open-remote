// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build linux

package agent

import (
	"os"
	"strings"
	"sync"

	"github.com/pepedd864/open-remote/internal/hostio"
)

var (
	linuxHostEnvOnce  sync.Once
	linuxOSVersionVal string
	linuxModelVal     string
)

func loadLinuxHostEnv() {
	linuxHostEnvOnce.Do(func() {
		if raw, err := os.ReadFile("/etc/os-release"); err == nil {
			for _, line := range strings.Split(string(raw), "\n") {
				if val, ok := strings.CutPrefix(strings.TrimSpace(line), "PRETTY_NAME="); ok {
					linuxOSVersionVal = strings.Trim(val, `"`)
					break
				}
			}
		}
		if raw, err := os.ReadFile("/sys/devices/virtual/dmi/id/product_name"); err == nil {
			model := strings.TrimSpace(string(raw))
			if model != "" && model != "System Product Name" && model != "Default string" {
				linuxModelVal = model
			}
		}
	})
}

func fillPlatformHostEnv(env *hostio.HostEnvironment) {
	loadLinuxHostEnv()
	if env.OSVersion == "" && linuxOSVersionVal != "" {
		env.OSVersion = linuxOSVersionVal
	}
	if env.Model == "" && linuxModelVal != "" {
		env.Model = linuxModelVal
	}
}
