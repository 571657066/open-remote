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

package appupdate

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"
)

var unsupportedLinuxOp = errors.New("unsupported Linux app-update operation")

func installationRoot(string) (string, error)    { return "", unsupportedLinuxOp }
func preflight(string) error                     { return unsupportedLinuxOp }
func validate(string, string, string) error      { return unsupportedLinuxOp }
func replace(string, string, func() error) error { return unsupportedLinuxOp }

func waitForExit(ctx context.Context, pid int) error {
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		switch err := syscall.Kill(pid, 0); {
		case errors.Is(err, syscall.ESRCH):
			return nil
		case err != nil:
			return err
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
		}
	}
}

func relaunch(executable, download string, failed bool) error {
	command := exec.Command(executable)
	command.Dir = filepath.Dir(executable)
	command.Env = restartEnvironment(download, failed)
	command.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	return command.Start()
}

// relaunchAfterExit waits for the previous GTK single-instance process to exit
// before launching the newly installed Linux binary so GApplication registers
// the updated instance instead of activating the exiting process.
func relaunchAfterExit(ctx context.Context, executable string, pid int, download string) error {
	if !filepath.IsAbs(executable) {
		return errors.New("relaunch executable must be an absolute path")
	}
	info, err := os.Stat(executable)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 {
		return errors.New("relaunch executable is missing or not executable")
	}
	ctx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()
	if err := waitForExit(ctx, pid); err != nil {
		return err
	}
	// Let dbus-daemon release the old GApplication bus name cleanly.
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(150 * time.Millisecond):
	}
	return relaunch(executable, download, false)
}
