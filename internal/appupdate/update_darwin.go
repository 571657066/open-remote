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

package appupdate

import (
	"context"
	"debug/macho"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
)

func installationRoot(executable string) (string, error) {
	dir := filepath.Dir(executable)
	contents := filepath.Dir(dir)
	root := filepath.Dir(contents)
	if filepath.Base(executable) != "OpenRemote" || filepath.Base(dir) != "MacOS" ||
		filepath.Base(contents) != "Contents" || filepath.Ext(root) != ".app" {
		return "", errors.New("OpenRemote is not running from an installed app bundle")
	}
	return root, nil
}

func preflight(string) error { return nil }

func validate(executable, payload, version string) error {
	root, err := installationRoot(executable)
	if err != nil {
		return err
	}
	candidate := filepath.Join(payload, "OpenRemote.app")
	installedID, err := bundleProperty(root, "CFBundleIdentifier")
	if err != nil {
		return err
	}
	candidateID, err := bundleProperty(candidate, "CFBundleIdentifier")
	if err != nil || candidateID != installedID {
		return errors.New("the update has a different macOS bundle identifier")
	}
	candidateVersion, err := bundleProperty(candidate, "CFBundleShortVersionString")
	if err != nil || candidateVersion != version {
		return errors.New("the macOS bundle version does not match the selected release")
	}
	for _, name := range []string{"OpenRemote", "open-remote"} {
		binary := filepath.Join(candidate, "Contents", "MacOS", name)
		info, err := os.Stat(binary)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 {
			return fmt.Errorf("missing macOS update executable: %s", name)
		}
		if !supportsArchitecture(binary) {
			return errors.New("the update does not support this Mac's architecture")
		}
	}
	if err := exec.Command("/usr/bin/codesign", "--verify", "--deep", "--strict", candidate).Run(); err != nil {
		return errors.New("the macOS update signature could not be verified")
	}
	requirements, err := exec.Command("/usr/bin/codesign", "-d", "-r-", root).CombinedOutput()
	if err != nil {
		return errors.New("the installed macOS app has no valid signing requirement")
	}
	for line := range strings.SplitSeq(string(requirements), "\n") {
		requirement, found := strings.CutPrefix(line, "designated => ")
		if !found {
			continue
		}
		// An ad-hoc signature's designated requirement names a hash of this
		// particular build. The SHA-256 from GitHub authenticates its update.
		if strings.HasPrefix(requirement, "cdhash ") {
			return nil
		}
		if err := exec.Command("/usr/bin/codesign", "--verify", "-R", "="+requirement, candidate).Run(); err != nil {
			return errors.New("the macOS update uses a different signing identity")
		}
		return nil
	}
	signature, err := exec.Command("/usr/bin/codesign", "-d", "--verbose=2", root).CombinedOutput()
	if err == nil && strings.Contains(string(signature), "\nSignature=adhoc\n") {
		return nil
	}
	return errors.New("the installed macOS app has no signing requirement")
}

func supportsArchitecture(path string) bool {
	cpu := macho.CpuArm64
	if runtime.GOARCH == "amd64" {
		cpu = macho.CpuAmd64
	}
	fat, err := macho.OpenFat(path)
	if err == nil {
		defer fat.Close()
		for _, arch := range fat.Arches {
			if arch.Cpu == cpu {
				return true
			}
		}
		return false
	}
	file, err := macho.Open(path)
	if err != nil {
		return false
	}
	defer file.Close()
	return file.Cpu == cpu
}

func bundleProperty(bundle, property string) (string, error) {
	data, err := exec.Command("/usr/bin/plutil", "-extract", property, "raw", "-o", "-",
		filepath.Join(bundle, "Contents", "Info.plist")).Output()
	return strings.TrimSpace(string(data)), err
}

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

func replace(executable, payload string, launch func() error) error {
	root, err := installationRoot(executable)
	if err != nil {
		return err
	}
	previous := filepath.Join(filepath.Dir(payload), "previous.app")
	if err := os.Rename(root, previous); err != nil {
		return err
	}
	restore := func(cause error) error {
		if err := os.Rename(previous, root); err != nil {
			return errors.Join(cause, errRecovery, err)
		}
		return cause
	}
	candidate := filepath.Join(payload, "OpenRemote.app")
	if err := os.Rename(candidate, root); err != nil {
		return restore(err)
	}
	if err := launch(); err != nil {
		if moveErr := os.Rename(root, candidate); moveErr != nil {
			return errors.Join(err, errRecovery, moveErr)
		}
		return restore(err)
	}
	return nil
}

func relaunch(executable, download string, failed bool) error {
	// Launch the executable directly so the new app receives the update
	// result and can remove the downloaded archive after the helper exits.
	command := exec.Command(executable)
	command.Env = restartEnvironment(download, failed)
	return command.Start()
}

func relaunchAfterExit(context.Context, string, int, string) error {
	return errors.New("unsupported update command on macOS")
}
