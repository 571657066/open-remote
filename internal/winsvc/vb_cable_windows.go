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

package winsvc

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

const vbCableURL = "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip"
const vbCableSHA256 = "bc44e8974191a5a2427d6c979e2dab08dbb09925f3f435dfa2f0ba3e45b6eb90"
const vbCablePackageLimit = 2 << 20

func installVBCable(ctx context.Context) error {
	data, err := downloadVBCable(ctx)
	if err != nil {
		return err
	}
	if len(data) > vbCablePackageLimit || fmt.Sprintf("%x", sha256.Sum256(data)) != vbCableSHA256 {
		return fmt.Errorf("VB-CABLE download did not match the verified package")
	}
	pack, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return err
	}
	dir, err := os.MkdirTemp("", "OpenRemote-VBCable-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	for _, file := range pack.File {
		if !filepath.IsLocal(file.Name) || filepath.Base(file.Name) != file.Name || !file.Mode().IsRegular() {
			return fmt.Errorf("unexpected file in VB-CABLE package: %q", file.Name)
		}
		contents, err := file.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(filepath.Join(dir, file.Name), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			contents.Close()
			return err
		}
		_, err = io.Copy(out, contents)
		contents.Close()
		closeErr := out.Close()
		if err != nil {
			return err
		}
		if closeErr != nil {
			return closeErr
		}
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	installer := "VBCABLE_Setup_x64.exe"
	if runtime.GOARCH == "386" {
		installer = "VBCABLE_Setup.exe"
	}
	return openVBCableSetup(dir, installer)
}

func downloadVBCable(ctx context.Context) ([]byte, error) {
	systemDir, err := windows.GetSystemDirectory()
	if err != nil {
		return nil, err
	}
	// Use the system curl over HTTP/1.1 for the vendor's ZIP response.
	cmd := exec.CommandContext(ctx, filepath.Join(systemDir, "curl.exe"), "--disable", "--http1.1",
		"--fail", "--silent", "--location", "--proto", "=https", "--proto-redir", "=https",
		"--max-time", "25", "--max-filesize", strconv.Itoa(vbCablePackageLimit), vbCableURL)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
	output, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	data, readErr := io.ReadAll(io.LimitReader(output, vbCablePackageLimit+1))
	if readErr != nil || len(data) > vbCablePackageLimit {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		return nil, fmt.Errorf("could not read bounded VB-CABLE download")
	}
	if err := cmd.Wait(); err != nil {
		return nil, fmt.Errorf("download VB-CABLE: %w", err)
	}
	return data, nil
}

// Layout of SHELLEXECUTEINFOW. Only the vendor setup program is elevated.
type vbCableShellExecute struct {
	size, mask                        uint32
	window                            windows.Handle
	verb, file, parameters, directory *uint16
	show                              int32
	instance                          windows.Handle
	idList                            uintptr
	class                             *uint16
	key                               windows.Handle
	hotkey                            uint32
	icon, process                     windows.Handle
}

func openVBCableSetup(dir, installer string) error {
	file, err := windows.UTF16PtrFromString(filepath.Join(dir, installer))
	if err != nil {
		return err
	}
	workingDir, err := windows.UTF16PtrFromString(dir)
	if err != nil {
		return err
	}
	verb, _ := windows.UTF16PtrFromString("runas")
	info := vbCableShellExecute{mask: 0x40 | 0x100, verb: verb, file: file, directory: workingDir, show: 1}
	info.size = uint32(unsafe.Sizeof(info))
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	ole := windows.NewLazySystemDLL("ole32.dll")
	initialized, _, _ := ole.NewProc("CoInitializeEx").Call(0, 2) // STA
	if int32(initialized) >= 0 {
		defer ole.NewProc("CoUninitialize").Call()
	}
	opened, _, err := windows.NewLazySystemDLL("shell32.dll").NewProc("ShellExecuteExW").Call(uintptr(unsafe.Pointer(&info)))
	if opened == 0 {
		return fmt.Errorf("open VB-CABLE Setup: %w", err)
	}
	if info.process == 0 {
		return fmt.Errorf("VB-CABLE Setup did not return a process handle")
	}
	defer windows.CloseHandle(info.process)
	if _, err := windows.WaitForSingleObject(info.process, windows.INFINITE); err != nil {
		return err
	}
	var exitCode uint32
	if err := windows.GetExitCodeProcess(info.process, &exitCode); err != nil {
		return err
	}
	if exitCode != 0 {
		return fmt.Errorf("VB-CABLE Setup exited with code %d", exitCode)
	}
	return nil
}
