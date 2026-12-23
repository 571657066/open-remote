// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
