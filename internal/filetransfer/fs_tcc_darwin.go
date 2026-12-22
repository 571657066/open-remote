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

//go:build darwin

package filetransfer

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

const (
	errMacTCCWaiting = "被控端 Mac 正在等待系统文件访问授权，请在被控端点击「允许」，或在被控端「设置 › 安全」中开启「完全磁盘访问权限」"
	errMacTCCDenied  = "被控端 Mac 未授予该目录访问权限，请在被控端「设置 › 安全」中开启「完全磁盘访问权限」"
)

var (
	tccGuardTimeout      = 5 * time.Second
	tccHasFullDiskAccess = probeMacFullDiskAccess
)

// probeMacFullDiskAccess checks whether this process (or its responsible
// macOS app) holds Full Disk Access by opening TCC.db read-only. Opening this
// file never triggers a macOS TCC consent popup.
func probeMacFullDiskAccess() bool {
	var candidates []string
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		candidates = append(candidates, filepath.Join(home, "Library", "Application Support", "com.apple.TCC", "TCC.db"))
	}
	candidates = append(candidates, "/Library/Application Support/com.apple.TCC/TCC.db")
	for _, p := range candidates {
		f, err := os.Open(p)
		if err == nil {
			_ = f.Close()
			return true
		}
		if errors.Is(err, syscall.EPERM) || errors.Is(err, syscall.EACCES) || errors.Is(err, fs.ErrPermission) {
			return false
		}
	}
	return false
}

func isMacTCCProtectedPath(clean string) bool {
	if clean == "" {
		return false
	}
	clean = filepath.Clean(clean)
	if clean == "/Volumes" || strings.HasPrefix(clean, "/Volumes/") {
		return true
	}
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		return false
	}
	home = filepath.Clean(home)
	for _, name := range []string{"Desktop", "Documents", "Downloads", "Movies", "Pictures", "Music"} {
		dir := filepath.Join(home, name)
		if clean == dir || strings.HasPrefix(clean, dir+string(filepath.Separator)) {
			return true
		}
	}
	return false
}

func needsMacTCCGuard(rawPath string) bool {
	if rawPath == "" || rawPath == VirtualComputerPath {
		return false
	}
	clean := normalizeAbsPath(rawPath)
	if clean == "" || !isMacTCCProtectedPath(clean) {
		return false
	}
	return !tccHasFullDiskAccess()
}

func runWithTCCGuard[T any](fn func() (T, error), onLateSuccess func(T)) (T, error) {
	type outcome struct {
		val T
		err error
	}
	ch := make(chan outcome)
	abandoned := make(chan struct{})
	go func() {
		v, err := fn()
		select {
		case ch <- outcome{val: v, err: err}:
		case <-abandoned:
			if err == nil && onLateSuccess != nil {
				onLateSuccess(v)
			}
		}
	}()
	timer := time.NewTimer(tccGuardTimeout)
	defer timer.Stop()
	select {
	case out := <-ch:
		return out.val, out.err
	case <-timer.C:
		close(abandoned)
		var zero T
		return zero, errors.New(errMacTCCWaiting)
	}
}

func listDirForHost(rawPath string) (ListResult, error) {
	if !needsMacTCCGuard(rawPath) {
		return ListDir(rawPath)
	}
	res, err := runWithTCCGuard(func() (ListResult, error) {
		return ListDir(rawPath)
	}, nil)
	if err != nil && (errors.Is(err, fs.ErrPermission) || strings.Contains(err.Error(), "没有访问该目录的权限")) {
		return ListResult{}, errors.New(errMacTCCDenied)
	}
	return res, err
}

func walkDirForHost(rawPath string, maxFiles int, maxBytes int64) (WalkResult, error) {
	if !needsMacTCCGuard(rawPath) {
		return WalkDir(rawPath, maxFiles, maxBytes)
	}
	res, err := runWithTCCGuard(func() (WalkResult, error) {
		return WalkDir(rawPath, maxFiles, maxBytes)
	}, nil)
	if err != nil && (errors.Is(err, fs.ErrPermission) || strings.Contains(err.Error(), "没有访问该目录的权限")) {
		return WalkResult{}, errors.New(errMacTCCDenied)
	}
	return res, err
}

func openFileForHost(clean string) (*os.File, error) {
	if !needsMacTCCGuard(clean) {
		f, err := os.Open(clean)
		if err != nil {
			return nil, errors.New("无法打开远端文件")
		}
		return f, nil
	}
	f, err := runWithTCCGuard(func() (*os.File, error) {
		return os.Open(clean)
	}, func(late *os.File) {
		if late != nil {
			_ = late.Close()
		}
	})
	if err != nil {
		if err.Error() == errMacTCCWaiting {
			return nil, err
		}
		if errors.Is(err, fs.ErrPermission) {
			return nil, errors.New(errMacTCCDenied)
		}
		return nil, errors.New("无法打开远端文件")
	}
	return f, nil
}
