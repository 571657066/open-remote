// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build linux

package hostinfo

import (
	"os"
	"strings"
)

func computerName() string {
	return linuxComputerName("/etc/machine-info", "/etc/hostname")
}

func linuxComputerName(machineInfoPath, hostnamePath string) string {
	if raw, err := os.ReadFile(machineInfoPath); err == nil {
		if pretty := ParseMachineInfoPrettyHostname(string(raw)); pretty != "" {
			return pretty
		}
	}
	if raw, err := os.ReadFile(hostnamePath); err == nil {
		for _, line := range strings.Split(string(raw), "\n") {
			line = strings.TrimSpace(strings.TrimSuffix(line, "\r"))
			if line != "" && !strings.HasPrefix(line, "#") {
				return StripHostnameDomainSuffix(line)
			}
		}
	}
	return ""
}
