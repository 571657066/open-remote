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

//go:build (darwin && !ios) || (linux && !android)

package terminal

import (
	"github.com/creack/pty"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
)

const shellLocale = "en_US.UTF-8"

func privateDirectory(dir string) error {
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	if i, e := os.Lstat(dir); e != nil || !i.IsDir() {
		return os.ErrPermission
	}
	return os.Chmod(dir, 0700)
}

type unixConsole struct {
	*os.File
	cmd *exec.Cmd
}

func (u *unixConsole) Resize(x, y int) error {
	return pty.Setsize(u.File, &pty.Winsize{Cols: uint16(x), Rows: uint16(y)})
}
func (u *unixConsole) Close() error {
	_ = syscall.Kill(-u.cmd.Process.Pid, syscall.SIGHUP)
	err := u.File.Close()
	_ = u.cmd.Wait()
	return err
}
func loginShell() string {
	shell := os.Getenv("SHELL")
	if filepath.IsAbs(shell) {
		if info, err := os.Stat(shell); err == nil && !info.IsDir() {
			return shell
		}
	}
	candidates := []string{"/bin/zsh", "/bin/bash", "/bin/sh"}
	if runtime.GOOS == "linux" {
		candidates = []string{"/bin/bash", "/bin/zsh", "/bin/sh"}
	}
	for _, candidate := range candidates {
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			return candidate
		}
	}
	return "/bin/sh"
}

func defaultShellLocale() string {
	if runtime.GOOS == "linux" {
		if lang := os.Getenv("LANG"); strings.Contains(strings.ToUpper(lang), "UTF-8") || strings.Contains(strings.ToUpper(lang), "UTF8") {
			return lang
		}
		return "C.UTF-8"
	}
	return shellLocale
}

func openConsole(x, y int) (console, error) {
	cmd := exec.Command(loginShell(), "-l")
	home, e := os.UserHomeDir()
	if e != nil {
		return nil, e
	}
	cmd.Dir = home
	locale := defaultShellLocale()
	cmd.Env = append(cmd.Environ(), "TERM=xterm-256color", "COLORTERM=truecolor", "LANG="+locale, "LC_ALL="+locale)
	f, e := pty.StartWithSize(cmd, &pty.Winsize{Cols: uint16(x), Rows: uint16(y)})
	if e != nil {
		return nil, e
	}
	return &unixConsole{f, cmd}, nil
}
