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

//go:build windows

package filetransfer

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"

	"golang.org/x/sys/windows"
)

func platformSysInfo() SysInfo {
	home, _ := os.UserHomeDir()
	defLocal := knownFolderPath(windows.FOLDERID_Documents, filepath.Join(home, "Documents"))
	if info, err := os.Stat(defLocal); err != nil || !info.IsDir() {
		defLocal = home
	}
	if defLocal == "" {
		defLocal = `C:\`
	}
	return SysInfo{
		Platform:     "windows",
		DefaultLocal: defLocal,
		Shortcuts:    buildShortcutsWindows(home),
	}
}

func buildShortcutsWindows(home string) []Entry {
	out := []Entry{{
		Name:        "此电脑",
		Path:        VirtualComputerPath,
		Kind:        "special",
		SpecialType: "computer",
		TypeLabel:   "系统",
		Size:        -1,
		Mutable:     false,
	}}
	for _, spec := range windowsSpecialSpecs(home) {
		if fi, err := os.Stat(spec.path); err == nil && fi.IsDir() {
			out = append(out, Entry{
				Name:        spec.label,
				Path:        spec.path,
				Kind:        "special",
				SpecialType: spec.specialType,
				TypeLabel:   "文件夹",
				Size:        -1,
				ModTime:     fi.ModTime().Unix(),
				Mutable:     false,
			})
		}
	}
	if home != "" {
		if fi, err := os.Stat(home); err == nil && fi.IsDir() {
			out = append(out, Entry{
				Name:        filepath.Base(home),
				Path:        home,
				Kind:        "special",
				SpecialType: "home",
				TypeLabel:   "文件夹",
				Size:        -1,
				ModTime:     fi.ModTime().Unix(),
				Mutable:     false,
			})
		}
	}
	out = append(out, windowsDrives()...)
	return out
}

type winSpecialSpec struct {
	specialType string
	label       string
	path        string
}

func windowsSpecialSpecs(home string) []winSpecialSpec {
	fallback := func(sub string) string {
		if home == "" {
			return ""
		}
		return filepath.Join(home, sub)
	}
	return []winSpecialSpec{
		{"videos", "视频", knownFolderPath(windows.FOLDERID_Videos, fallback("Videos"))},
		{"pictures", "图片", knownFolderPath(windows.FOLDERID_Pictures, fallback("Pictures"))},
		{"documents", "文档", knownFolderPath(windows.FOLDERID_Documents, fallback("Documents"))},
		{"downloads", "下载", knownFolderPath(windows.FOLDERID_Downloads, fallback("Downloads"))},
		{"music", "音乐", knownFolderPath(windows.FOLDERID_Music, fallback("Music"))},
		{"desktop", "桌面", knownFolderPath(windows.FOLDERID_Desktop, fallback("Desktop"))},
	}
}

func knownFolderPath(folderID *windows.KNOWNFOLDERID, fallback string) string {
	p, err := windows.KnownFolderPath(folderID, 0)
	if err == nil && p != "" {
		return filepath.Clean(p)
	}
	return fallback
}

func windowsDrives() []Entry {
	n, err := windows.GetLogicalDriveStrings(0, nil)
	if err != nil || n == 0 {
		return nil
	}
	buf := make([]uint16, n+1)
	n, err = windows.GetLogicalDriveStrings(uint32(len(buf)), &buf[0])
	if err != nil || n == 0 {
		return nil
	}
	var drives []Entry
	i := 0
	for i < int(n) {
		if buf[i] == 0 {
			break
		}
		end := i
		for end < int(n) && buf[end] != 0 {
			end++
		}
		root := syscall.UTF16ToString(buf[i:end])
		i = end + 1
		if root == "" {
			continue
		}
		letter := strings.TrimSuffix(strings.ToUpper(root), `\`)
		label := volumeLabel(root)
		displayName := fmt.Sprintf("本地磁盘 (%s)", letter)
		if label != "" {
			displayName = fmt.Sprintf("%s (%s)", label, letter)
		}
		drives = append(drives, Entry{
			Name:      displayName,
			Path:      root,
			Kind:      "drive",
			TypeLabel: "磁盘",
			Size:      -1,
			ModTime:   0,
			Mutable:   false,
		})
	}
	return drives
}

func volumeLabel(root string) string {
	rootPtr, err := windows.UTF16PtrFromString(root)
	if err != nil {
		return ""
	}
	var nameBuf [261]uint16
	err = windows.GetVolumeInformation(
		rootPtr,
		&nameBuf[0],
		uint32(len(nameBuf)),
		nil,
		nil,
		nil,
		nil,
		0,
	)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(windows.UTF16ToString(nameBuf[:]))
}

func virtualComputerList() ListResult {
	home, _ := os.UserHomeDir()
	var entries []Entry
	entries = append(entries, windowsDrives()...)
	for _, spec := range windowsSpecialSpecs(home) {
		if spec.path == "" {
			continue
		}
		fi, err := os.Stat(spec.path)
		if err != nil || !fi.IsDir() {
			continue
		}
		entries = append(entries, Entry{
			Name:        spec.label,
			Path:        spec.path,
			Kind:        "special",
			SpecialType: spec.specialType,
			TypeLabel:   "文件夹",
			Size:        -1,
			ModTime:     fi.ModTime().Unix(),
			Mutable:     false,
		})
	}
	return ListResult{
		Path:        VirtualComputerPath,
		DisplayPath: "此电脑",
		ParentPath:  "",
		Writable:    false,
		IsVirtual:   true,
		Entries:     entries,
	}
}

func parentOf(clean string) string {
	if isDriveRoot(clean) {
		return VirtualComputerPath
	}
	return filepath.Dir(clean)
}

func isDriveRoot(clean string) bool {
	vol := filepath.VolumeName(clean)
	return vol != "" && strings.EqualFold(clean, vol+`\`)
}

func isProtectedPath(clean string) bool {
	if clean == "" || clean == VirtualComputerPath || isDriveRoot(clean) {
		return true
	}
	lower := strings.ToLower(clean)
	if sysDrive := os.Getenv("SystemRoot"); sysDrive != "" && strings.EqualFold(clean, filepath.Clean(sysDrive)) {
		return true
	}
	if strings.HasSuffix(lower, `\users`) && len(lower) <= 8 {
		return true
	}
	home, _ := os.UserHomeDir()
	if home != "" {
		home = filepath.Clean(home)
		if strings.EqualFold(clean, home) {
			return true
		}
		for _, spec := range windowsSpecialSpecs(home) {
			if spec.path != "" && strings.EqualFold(clean, filepath.Clean(spec.path)) {
				return true
			}
		}
	}
	return false
}

func directoryWritable(path string) bool {
	p, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return false
	}
	handle, err := windows.CreateFile(p, windows.FILE_WRITE_DATA|windows.FILE_APPEND_DATA,
		windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE,
		nil, windows.OPEN_EXISTING, windows.FILE_FLAG_BACKUP_SEMANTICS, 0)
	if err != nil {
		return false
	}
	_ = windows.CloseHandle(handle)
	return true
}

func moveNoReplace(from, to string) error {
	src, err := windows.UTF16PtrFromString(from)
	if err != nil {
		return err
	}
	dst, err := windows.UTF16PtrFromString(to)
	if err != nil {
		return err
	}
	return windows.MoveFileEx(src, dst, 0)
}
