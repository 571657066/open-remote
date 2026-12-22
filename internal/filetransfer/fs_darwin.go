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
	"os"
	"path/filepath"
	"strings"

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
		Platform:     "darwin",
		DefaultLocal: defLocal,
		Shortcuts:    buildShortcutsDarwin(home),
	}
}

func buildShortcutsDarwin(home string) []Entry {
	out := []Entry{{
		Name:        "此电脑",
		Path:        VirtualComputerPath,
		Kind:        "special",
		SpecialType: "computer",
		TypeLabel:   "系统",
		Size:        -1,
		Mutable:     false,
	}}
	for _, item := range darwinSpecialSpecs(home) {
		if fi, err := os.Stat(item.path); err == nil && fi.IsDir() {
			out = append(out, Entry{
				Name:        item.label,
				Path:        item.path,
				Kind:        "special",
				SpecialType: item.specialType,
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
	for _, d := range darwinVolumes() {
		out = append(out, d)
	}
	return out
}

type specialSpec struct {
	specialType string
	label       string
	path        string
}

func darwinSpecialSpecs(home string) []specialSpec {
	if home == "" {
		return nil
	}
	return []specialSpec{
		{"videos", "视频", filepath.Join(home, "Movies")},
		{"pictures", "图片", filepath.Join(home, "Pictures")},
		{"documents", "我的文档", filepath.Join(home, "Documents")},
		{"downloads", "下载", filepath.Join(home, "Downloads")},
		{"music", "音乐", filepath.Join(home, "Music")},
		{"desktop", "桌面", filepath.Join(home, "Desktop")},
	}
}

func darwinVolumes() []Entry {
	items, err := os.ReadDir("/Volumes")
	if err != nil {
		return []Entry{{
			Name:      "Macintosh HD",
			Path:      "/",
			Kind:      "drive",
			TypeLabel: "磁盘",
			Size:      -1,
			Mutable:   false,
		}}
	}
	var drives []Entry
	for _, de := range items {
		name := de.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		volPath := filepath.Join("/Volumes", name)
		resolved := volPath
		if target, err := os.Readlink(volPath); err == nil {
			if target == "/" {
				resolved = "/"
			} else if filepath.IsAbs(target) {
				resolved = filepath.Clean(target)
			}
		}
		fi, err := os.Stat(resolved)
		if err != nil || !fi.IsDir() {
			continue
		}
		drives = append(drives, Entry{
			Name:      name,
			Path:      resolved,
			Kind:      "drive",
			TypeLabel: "磁盘",
			Size:      -1,
			ModTime:   fi.ModTime().Unix(),
			Mutable:   false,
		})
	}
	if len(drives) == 0 {
		drives = append(drives, Entry{
			Name:      "Macintosh HD",
			Path:      "/",
			Kind:      "drive",
			TypeLabel: "磁盘",
			Size:      -1,
			Mutable:   false,
		})
	}
	return drives
}

func virtualComputerList() ListResult {
	home, _ := os.UserHomeDir()
	var entries []Entry
	for _, item := range darwinSpecialSpecs(home) {
		fi, err := os.Stat(item.path)
		if err != nil || !fi.IsDir() {
			continue
		}
		entries = append(entries, Entry{
			Name:        item.label,
			Path:        item.path,
			Kind:        "special",
			SpecialType: item.specialType,
			TypeLabel:   "文件夹",
			Size:        -1,
			ModTime:     fi.ModTime().Unix(),
			Mutable:     false,
		})
	}
	entries = append(entries, darwinVolumes()...)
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
	return clean == "/" || filepath.Dir(clean) == "/Volumes"
}

func isProtectedPath(clean string) bool {
	if clean == "" || clean == VirtualComputerPath || clean == "/" {
		return true
	}
	switch clean {
	case "/Volumes", "/Users", "/System", "/Applications", "/Library", "/bin", "/sbin", "/usr", "/etc", "/var", "/private", "/tmp":
		return true
	}
	if strings.HasPrefix(clean, "/Volumes/") && !strings.Contains(strings.TrimPrefix(clean, "/Volumes/"), "/") {
		return true
	}
	home, _ := os.UserHomeDir()
	if home != "" {
		home = filepath.Clean(home)
		if clean == home {
			return true
		}
		for _, item := range darwinSpecialSpecs(home) {
			if clean == filepath.Clean(item.path) {
				return true
			}
		}
	}
	return false
}

func directoryWritable(path string) bool {
	return unix.Access(path, unix.W_OK|unix.X_OK) == nil
}

func moveNoReplace(from, to string) error {
	return unix.RenamexNp(from, to, unix.RENAME_EXCL)
}
