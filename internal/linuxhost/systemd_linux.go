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
	"strings"
)

const SystemdUnitName = "open-remote-host.service"

func SystemdUnitPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "systemd", "user", SystemdUnitName), nil
}

func RenderSystemdUserUnit(binaryPath, workerPath, configPath string) string {
	var b strings.Builder
	b.WriteString("[Unit]\n")
	b.WriteString("Description=Open Remote Linux Host (X11)\n")
	b.WriteString("After=graphical-session.target network-online.target\n")
	b.WriteString("Wants=network-online.target\n\n")
	b.WriteString("[Service]\n")
	b.WriteString("Type=simple\n")
	if workerPath != "" {
		fmt.Fprintf(&b, "Environment=OPENREMOTE_LINUX_WORKER=%s\n", workerPath)
	}
	if configPath != "" {
		fmt.Fprintf(&b, "Environment=OPENREMOTE_HOST_CONFIG=%s\n", configPath)
	}
	fmt.Fprintf(&b, "ExecStart=%s host run\n", binaryPath)
	b.WriteString("Restart=on-failure\n")
	b.WriteString("RestartSec=3\n\n")
	b.WriteString("[Install]\n")
	b.WriteString("WantedBy=graphical-session.target default.target\n")
	return b.String()
}

func InstallUserService(binaryPath, workerPath, configPath string, startNow bool) (string, error) {
	if binaryPath == "" {
		exe, err := os.Executable()
		if err != nil {
			return "", err
		}
		binaryPath, err = filepath.Abs(exe)
		if err != nil {
			return "", err
		}
	}
	if workerPath == "" {
		if found, err := FindWorkerBinary(""); err == nil {
			workerPath = found
		}
	}
	unitPath, err := SystemdUnitPath()
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(unitPath), 0o755); err != nil {
		return "", err
	}
	content := RenderSystemdUserUnit(binaryPath, workerPath, configPath)
	if err := os.WriteFile(unitPath, []byte(content), 0o644); err != nil {
		return "", err
	}
	if out, err := exec.Command("systemctl", "--user", "daemon-reload").CombinedOutput(); err != nil {
		return unitPath, fmt.Errorf("systemctl --user daemon-reload: %w (%s)", err, strings.TrimSpace(string(out)))
	}
	args := []string{"--user", "enable"}
	if startNow {
		args = append(args, "--now")
	}
	args = append(args, SystemdUnitName)
	if out, err := exec.Command("systemctl", args...).CombinedOutput(); err != nil {
		return unitPath, fmt.Errorf("systemctl %s: %w (%s)", strings.Join(args, " "), err, strings.TrimSpace(string(out)))
	}
	return unitPath, nil
}

func UninstallUserService() error {
	_ = exec.Command("systemctl", "--user", "disable", "--now", SystemdUnitName).Run()
	unitPath, err := SystemdUnitPath()
	if err != nil {
		return err
	}
	if err := os.Remove(unitPath); err != nil && !os.IsNotExist(err) {
		return err
	}
	_ = exec.Command("systemctl", "--user", "daemon-reload").Run()
	return nil
}
