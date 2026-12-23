// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
