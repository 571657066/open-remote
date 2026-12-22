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
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	"github.com/pepedd864/open-remote/internal/winsvc"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
)

func installationRoot(executable string) (string, error) {
	if !strings.EqualFold(filepath.Base(executable), "OpenRemote.exe") {
		return "", errors.New("OpenRemote is not running from an installed Windows bundle")
	}
	return filepath.Dir(executable), nil
}

func validate(executable, payload, version string) error {
	for _, name := range []string{
		"OpenRemote.exe", "open-remote.exe", "OpenRemoteDesktopHelper.exe",
		"flutter_windows.dll", filepath.Join("data", "flutter_assets", "AssetManifest.bin"),
	} {
		info, err := os.Lstat(filepath.Join(payload, name))
		if err != nil || !info.Mode().IsRegular() {
			return fmt.Errorf("missing file in Windows bundle: %s", name)
		}
	}
	info, err := fileVersion(filepath.Join(payload, "OpenRemote.exe"))
	if err != nil || info != version {
		return errors.New("the Windows bundle version does not match the selected release")
	}
	return nil
}

func fileVersion(path string) (string, error) {
	var ignored windows.Handle
	size, err := windows.GetFileVersionInfoSize(path, &ignored)
	if err != nil {
		return "", err
	}
	data := make([]byte, size)
	if err := windows.GetFileVersionInfo(path, 0, size, unsafe.Pointer(&data[0])); err != nil {
		return "", err
	}
	var info *windows.VS_FIXEDFILEINFO
	var length uint32
	err = windows.VerQueryValue(unsafe.Pointer(&data[0]), "\\", unsafe.Pointer(&info), &length)
	if err != nil || info == nil {
		return "", errors.Join(errors.New("missing Windows executable version"), err)
	}
	return fmt.Sprintf("%d.%d.%d", info.FileVersionMS>>16, info.FileVersionMS&0xffff, info.FileVersionLS>>16), nil
}

func preflight(executable string) error {
	service, err := serviceForUpdate(executable)
	if service != nil {
		service.Close()
	}
	return err
}

func serviceForUpdate(executable string) (*mgr.Service, error) {
	manager, err := windows.OpenSCManager(nil, nil, windows.SC_MANAGER_CONNECT)
	if err != nil {
		return nil, err
	}
	defer windows.CloseServiceHandle(manager)
	name, err := windows.UTF16PtrFromString(winsvc.Name)
	if err != nil {
		return nil, err
	}
	handle, err := windows.OpenService(manager, name, windows.SERVICE_QUERY_CONFIG|windows.SERVICE_QUERY_STATUS)
	if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	query := &mgr.Service{Name: winsvc.Name, Handle: handle}
	defer query.Close()
	config, err := query.Config()
	if err != nil {
		return nil, err
	}
	args, err := windows.DecomposeCommandLine(config.BinaryPathName)
	if err != nil || len(args) == 0 {
		return nil, errors.New("could not identify the Windows service executable")
	}
	worker, err := filepath.EvalSymlinks(args[0])
	if err != nil {
		worker = args[0]
	}
	if !strings.EqualFold(filepath.Clean(worker), filepath.Join(filepath.Dir(executable), "open-remote.exe")) {
		return nil, nil
	}
	status, err := query.Query()
	if err != nil || status.State == svc.Stopped {
		return nil, err
	}
	handle, err = windows.OpenService(manager, name, windows.SERVICE_QUERY_STATUS|windows.SERVICE_STOP|windows.SERVICE_START)
	if errors.Is(err, windows.ERROR_ACCESS_DENIED) {
		return nil, errors.New("update_requires_administrator")
	}
	if err != nil {
		return nil, err
	}
	return &mgr.Service{Name: winsvc.Name, Handle: handle}, nil
}

func waitForExit(ctx context.Context, pid int) error {
	handle, err := windows.OpenProcess(windows.SYNCHRONIZE, false, uint32(pid))
	if errors.Is(err, windows.ERROR_INVALID_PARAMETER) {
		return nil
	}
	if err != nil {
		return err
	}
	defer windows.CloseHandle(handle)
	for ctx.Err() == nil {
		result, err := windows.WaitForSingleObject(handle, 100)
		if err != nil || result == windows.WAIT_OBJECT_0 {
			return err
		}
	}
	return ctx.Err()
}

func changeService(service *mgr.Service, start bool) error {
	if service == nil {
		return nil
	}
	state := svc.Stopped
	var err error
	if start {
		state = svc.Running
		err = service.Start()
		if errors.Is(err, windows.ERROR_SERVICE_ALREADY_RUNNING) {
			err = nil
		}
	} else {
		_, err = service.Control(svc.Stop)
		if errors.Is(err, windows.ERROR_SERVICE_NOT_ACTIVE) {
			err = nil
		}
	}
	if err != nil {
		return err
	}
	for until := time.Now().Add(15 * time.Second); time.Now().Before(until); time.Sleep(150 * time.Millisecond) {
		status, err := service.Query()
		if err != nil {
			return err
		}
		if status.State == state {
			return nil
		}
	}
	return errors.New("the OpenRemote service did not change state")
}

func replace(executable, payload string, launch func() error) error {
	root, err := installationRoot(executable)
	if err != nil {
		return err
	}
	service, err := serviceForUpdate(executable)
	if err != nil {
		return err
	}
	if service != nil {
		defer service.Close()
	}
	if err := changeService(service, false); err != nil {
		return errors.Join(err, changeService(service, true))
	}
	rollback, err := overlay(root, payload, filepath.Join(filepath.Dir(payload), "previous"))
	if err != nil {
		return errors.Join(err, changeService(service, true))
	}
	if err := changeService(service, true); err != nil {
		return errors.Join(err, changeService(service, false), rollback(), changeService(service, true))
	}
	if err := launch(); err != nil {
		return errors.Join(err, changeService(service, false), rollback(), changeService(service, true))
	}
	return nil
}

// A portable Windows install may share a folder with user files. Move only
// paths supplied by the package and record the old files for rollback.
func overlay(root, payload, backup string) (func() error, error) {
	type move struct {
		destination string
		previous    string
		installed   bool
	}
	var moves []move
	var directories []string
	rollback := func() error {
		var result error
		for i := len(moves) - 1; i >= 0; i-- {
			m := moves[i]
			if m.installed {
				result = errors.Join(result, os.Remove(m.destination))
			}
			if m.previous != "" {
				result = errors.Join(result, os.Rename(m.previous, m.destination))
			}
		}
		for i := len(directories) - 1; i >= 0; i-- {
			result = errors.Join(result, os.Remove(directories[i]))
		}
		if result != nil {
			return errors.Join(errRecovery, result)
		}
		return nil
	}
	err := filepath.WalkDir(payload, func(path string, entry fs.DirEntry, err error) error {
		if err != nil || path == payload {
			return err
		}
		rel, err := filepath.Rel(payload, path)
		if err != nil {
			return err
		}
		destination := filepath.Join(root, rel)
		name, err := windows.UTF16PtrFromString(destination)
		if err != nil {
			return err
		}
		attrs, err := windows.GetFileAttributes(name)
		exists := err == nil
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		if exists && (attrs&windows.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
			(attrs&windows.FILE_ATTRIBUTE_DIRECTORY != 0) != entry.IsDir()) {
			return fmt.Errorf("incompatible update path: %s", rel)
		}
		if entry.IsDir() {
			if !exists {
				if err := os.Mkdir(destination, 0755); err != nil {
					return err
				}
				directories = append(directories, destination)
			}
			return nil
		}
		m := move{destination: destination}
		if exists {
			previous := filepath.Join(backup, rel)
			if err := os.MkdirAll(filepath.Dir(previous), 0700); err != nil {
				return err
			}
			if err := os.Rename(destination, previous); err != nil {
				return err
			}
			m.previous = previous
		}
		moves = append(moves, m)
		if err := os.Rename(path, destination); err != nil {
			return err
		}
		moves[len(moves)-1].installed = true
		return nil
	})
	if err != nil {
		return nil, errors.Join(err, rollback())
	}
	return rollback, nil
}

func relaunch(executable, download string, failed bool) error {
	command := exec.Command(executable)
	command.Dir = filepath.Dir(executable)
	command.Env = restartEnvironment(download, failed)
	return command.Start()
}

func relaunchAfterExit(context.Context, string, int, string) error {
	return errors.New("unsupported update command on Windows")
}
