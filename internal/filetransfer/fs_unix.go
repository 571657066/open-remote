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

//go:build !darwin && !windows

package filetransfer

import (
	"os"
	"path/filepath"

	"golang.org/x/sys/unix"
)

func platformSysInfo() SysInfo {
	home, _ := os.UserHomeDir()
	defLocal := filepath.Join(home, "Documents")
	if info, err := os.Stat(defLocal); err != nil || !info.IsDir() {
		defLocal = home
	}
	if defLocal == "" {
		defLocal = "/"
	}
	return SysInfo{
		Platform:     "linux",
		DefaultLocal: defLocal,
		Shortcuts:    buildShortcutsUnix(home),
	}
}

func buildShortcutsUnix(home string) []Entry {
	out := []Entry{{
		Name:        "此电脑",
		Path:        VirtualComputerPath,
		Kind:        "special",
		SpecialType: "computer",
		TypeLabel:   "系统",
		Size:        -1,
		Mutable:     false,
	}}
	for _, spec := range unixSpecialSpecs(home) {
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
	out = append(out, Entry{
		Name:      "根目录 (/)",
		Path:      "/",
		Kind:      "drive",
		TypeLabel: "磁盘",
		Size:      -1,
		Mutable:   false,
	})
	return out
}

type unixSpec struct {
	specialType string
	label       string
	path        string
}

func unixSpecialSpecs(home string) []unixSpec {
	if home == "" {
		return nil
	}
	return []unixSpec{
		{"home", "主目录", home},
		{"videos", "视频", filepath.Join(home, "Videos")},
		{"pictures", "图片", filepath.Join(home, "Pictures")},
		{"documents", "我的文档", filepath.Join(home, "Documents")},
		{"downloads", "下载", filepath.Join(home, "Downloads")},
		{"music", "音乐", filepath.Join(home, "Music")},
		{"desktop", "桌面", filepath.Join(home, "Desktop")},
	}
}

func virtualComputerList() ListResult {
	home, _ := os.UserHomeDir()
	var entries []Entry
	for _, spec := range unixSpecialSpecs(home) {
		if fi, err := os.Stat(spec.path); err == nil && fi.IsDir() {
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
	}
	entries = append(entries, Entry{
		Name:      "根目录 (/)",
		Path:      "/",
		Kind:      "drive",
		TypeLabel: "磁盘",
		Size:      -1,
		Mutable:   false,
	})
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
	if clean == "/" {
		return VirtualComputerPath
	}
	return filepath.Dir(clean)
}

func isDriveRoot(clean string) bool {
	return clean == "/"
}

func isProtectedPath(clean string) bool {
	if clean == "" || clean == VirtualComputerPath || clean == "/" {
		return true
	}
	for _, sys := range []string{"/bin", "/boot", "/dev", "/etc", "/lib", "/lib64", "/proc", "/root", "/run", "/sbin", "/sys", "/tmp", "/usr", "/var"} {
		if clean == sys {
			return true
		}
	}
	home, _ := os.UserHomeDir()
	if home != "" {
		home = filepath.Clean(home)
		if clean == home {
			return true
		}
		for _, spec := range unixSpecialSpecs(home) {
			if clean == filepath.Clean(spec.path) {
				return true
			}
		}
	}
	return false
}

func directoryWritable(path string) bool {
	return unix.Access(path, unix.W_OK|unix.X_OK) == nil
}
