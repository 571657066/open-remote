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
