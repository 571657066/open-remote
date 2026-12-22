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

package filetransfer

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"time"
	"unicode"

	"github.com/pepedd864/open-remote/internal/hostinfo"
)

// VirtualComputerPath is the cross-platform virtual root ("此电脑") listing
// user shortcut directories and mounted drives/volumes.
const VirtualComputerPath = "__computer__"

const (
	DefaultMaxWalkFiles = 50000
	DefaultMaxWalkBytes = 256 << 30 // 256 GiB safety cap per single folder action
)

type Entry struct {
	Name        string `json:"name"`
	Path        string `json:"path"`
	Kind        string `json:"kind"`                  // "drive" | "special" | "dir" | "file"
	SpecialType string `json:"specialType,omitempty"` // "videos"|"pictures"|"documents"|"downloads"|"music"|"desktop"|"home"
	TypeLabel   string `json:"typeLabel"`
	Ext         string `json:"ext,omitempty"`
	Size        int64  `json:"size"`    // -1 for dirs/drives/specials
	ModTime     int64  `json:"modTime"` // Unix seconds (0 for drives/unknown)
	Mutable     bool   `json:"mutable"`
	Writable    bool   `json:"writable,omitempty"`
	Symlink     bool   `json:"symlink,omitempty"`
}

type ListResult struct {
	Path        string  `json:"path"`
	DisplayPath string  `json:"displayPath"`
	ParentPath  string  `json:"parentPath"`
	Writable    bool    `json:"writable"`
	IsVirtual   bool    `json:"isVirtual"`
	Entries     []Entry `json:"entries"`
}

type SysInfo struct {
	Hostname      string  `json:"hostname"`
	Platform      string  `json:"platform"` // "windows" | "darwin" | "linux"
	PathSep       string  `json:"pathSep"`
	DefaultLocal  string  `json:"defaultLocal"`
	DefaultRemote string  `json:"defaultRemote"`
	Shortcuts     []Entry `json:"shortcuts"`
}

type WalkFile struct {
	RelPath string `json:"relPath"` // forward-slash relative path
	AbsPath string `json:"absPath"`
	Size    int64  `json:"size"`
	ModTime int64  `json:"modTime"`
}

type WalkResult struct {
	RootName   string     `json:"rootName"`
	RootPath   string     `json:"rootPath"`
	Dirs       []string   `json:"dirs"`
	Files      []WalkFile `json:"files"`
	TotalBytes int64      `json:"totalBytes"`
}

// GetSysInfo returns host platform metadata, default starting paths, and
// shortcut directories for path dropdowns.
func GetSysInfo() SysInfo {
	host := hostinfo.DeviceNameWithFallback(runtime.GOOS)
	info := platformSysInfo()
	info.Hostname = host
	info.PathSep = string(filepath.Separator)
	info.DefaultRemote = VirtualComputerPath
	return info
}

// ListDir lists either the virtual "此电脑" root or a real directory.
func ListDir(rawPath string) (ListResult, error) {
	path := rawPath
	if path == "" || path == VirtualComputerPath {
		return virtualComputerList(), nil
	}
	clean := normalizeAbsPath(path)
	if clean == "" {
		return ListResult{}, fmt.Errorf("无效的路径")
	}
	info, err := os.Stat(clean)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return ListResult{}, fmt.Errorf("目录不存在")
		}
		if errors.Is(err, fs.ErrPermission) {
			return ListResult{}, fmt.Errorf("没有访问该目录的权限")
		}
		return ListResult{}, fmt.Errorf("无法读取目录：%w", err)
	}
	if !info.IsDir() {
		return ListResult{}, fmt.Errorf("目标不是文件夹")
	}
	dirEntries, err := os.ReadDir(clean)
	if err != nil {
		if errors.Is(err, fs.ErrPermission) {
			return ListResult{}, fmt.Errorf("没有访问该目录的权限")
		}
		return ListResult{}, fmt.Errorf("无法列出目录内容：%w", err)
	}

	entries := make([]Entry, 0, len(dirEntries))
	for _, de := range dirEntries {
		name := de.Name()
		if isHiddenTempFile(name) {
			continue
		}
		fullPath := filepath.Join(clean, name)
		fi, err := de.Info()
		if err != nil {
			continue
		}
		isDir := de.IsDir()
		symlink := de.Type()&os.ModeSymlink != 0
		if symlink {
			if targetInfo, statErr := os.Stat(fullPath); statErr == nil {
				fi = targetInfo
				isDir = targetInfo.IsDir()
			}
		}
		if isDir {
			entries = append(entries, Entry{
				Name:      name,
				Path:      fullPath,
				Kind:      "dir",
				TypeLabel: "文件夹",
				Size:      -1,
				ModTime:   fi.ModTime().Unix(),
				Mutable:   !isProtectedPath(fullPath),
				Writable:  !symlink && directoryWritable(fullPath),
				Symlink:   symlink,
			})
			continue
		}
		if !fi.Mode().IsRegular() && !symlink {
			continue
		}
		typeLabel, ext := DescribeFileType(name, false)
		entries = append(entries, Entry{
			Name:      name,
			Path:      fullPath,
			Kind:      "file",
			TypeLabel: typeLabel,
			Ext:       ext,
			Size:      fi.Size(),
			ModTime:   fi.ModTime().Unix(),
			Mutable:   !isProtectedPath(fullPath),
			Symlink:   symlink,
		})
	}

	sort.SliceStable(entries, func(i, j int) bool {
		di := entries[i].Kind != "file"
		dj := entries[j].Kind != "file"
		if di != dj {
			return di
		}
		return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
	})

	return ListResult{
		Path:        clean,
		DisplayPath: clean,
		ParentPath:  parentOf(clean),
		Writable:    directoryWritable(clean),
		IsVirtual:   false,
		Entries:     entries,
	}, nil
}

// MakeDir creates a new directory inside parentPath.
func MakeDir(parentPath, name string) (Entry, error) {
	return makeDir(parentPath, name, "")
}

// makeDir creates name inside parentPath. When the name is taken, conflict
// "rename" picks "name (n)", "overwrite" reuses an existing real directory
// (merging a transferred folder into it), and anything else fails.
func makeDir(parentPath, name, conflict string) (Entry, error) {
	rename := conflict == "rename"
	merge := conflict == "overwrite"
	if strings.TrimSpace(parentPath) == "" || parentPath == VirtualComputerPath {
		return Entry{}, fmt.Errorf("此视图下无法新建文件夹")
	}
	parent := normalizeAbsPath(parentPath)
	if parent == "" {
		return Entry{}, fmt.Errorf("无效的目标目录")
	}
	if !safeEntryName(name, rename || merge) {
		return Entry{}, fmt.Errorf("文件夹名称包含非法字符或为系统保留名称")
	}
	var target string
	for suffix := 0; ; suffix++ {
		candidate := name
		if suffix != 0 {
			candidate = fmt.Sprintf("%s (%d)", name, suffix)
		}
		target = filepath.Join(parent, candidate)
		err := os.Mkdir(target, 0755)
		switch {
		case err == nil:
			name = candidate
		case errors.Is(err, fs.ErrExist):
			if rename && suffix < 999 {
				continue
			}
			if merge {
				if fi, statErr := os.Lstat(target); statErr == nil && fi.IsDir() && fi.Mode()&os.ModeSymlink == 0 {
					break
				}
			}
			return Entry{}, fmt.Errorf("同名文件或文件夹已存在")
		case errors.Is(err, fs.ErrPermission):
			return Entry{}, fmt.Errorf("没有权限在此目录创建文件夹")
		default:
			return Entry{}, fmt.Errorf("创建文件夹失败：%w", err)
		}
		break
	}
	fi, err := os.Stat(target)
	mod := int64(0)
	if err == nil {
		mod = fi.ModTime().Unix()
	}
	return Entry{
		Name:      name,
		Path:      target,
		Kind:      "dir",
		TypeLabel: "文件夹",
		Size:      -1,
		ModTime:   mod,
		Mutable:   !isProtectedPath(target),
		Writable:  true,
	}, nil
}

// MakeDirTree ensures a set of validated slash-separated relative subdirectories
// exist inside parentPath.
func MakeDirTree(parentPath string, relDirs []string) error {
	if strings.TrimSpace(parentPath) == "" || parentPath == VirtualComputerPath {
		return fmt.Errorf("此视图下无法创建目录")
	}
	parent := normalizeAbsPath(parentPath)
	if parent == "" {
		return fmt.Errorf("无效的目标目录")
	}
	root, err := os.OpenRoot(parent)
	if err != nil {
		return fmt.Errorf("无法打开目标目录：%w", err)
	}
	defer root.Close()
	for _, rel := range relDirs {
		cleaned, err := ValidateRelativePath(rel)
		if err != nil {
			return err
		}
		if err := root.MkdirAll(filepath.FromSlash(cleaned), 0755); err != nil {
			return err
		}
	}
	return nil
}

// RenameEntry renames a regular file or directory within its parent directory.
func RenameEntry(rawPath, newName string) (Entry, error) {
	if strings.TrimSpace(rawPath) == "" || rawPath == VirtualComputerPath {
		return Entry{}, fmt.Errorf("无法重命名该项")
	}
	clean := normalizeAbsPath(rawPath)
	if clean == "" || isProtectedPath(clean) {
		return Entry{}, fmt.Errorf("系统目录或磁盘不允许重命名")
	}
	if !safeEntryName(newName, true) {
		return Entry{}, fmt.Errorf("名称包含非法字符或为系统保留名称")
	}
	parent := filepath.Dir(clean)
	oldName := filepath.Base(clean)
	if oldName == newName {
		fi, err := os.Lstat(clean)
		if err != nil {
			return Entry{}, fmt.Errorf("目标不存在")
		}
		return entryFromFileInfo(clean, oldName, fi), nil
	}
	dst := filepath.Join(parent, newName)
	err := moveNoReplace(clean, dst)
	if errors.Is(err, fs.ErrExist) && strings.EqualFold(oldName, newName) {
		oldInfo, oldErr := os.Lstat(clean)
		newInfo, newErr := os.Lstat(dst)
		if oldErr == nil && newErr == nil && os.SameFile(oldInfo, newInfo) {
			err = os.Rename(clean, dst)
		}
	}
	if err != nil {
		return Entry{}, fmt.Errorf("重命名失败：%w", err)
	}
	fi, err := os.Lstat(dst)
	if err != nil {
		return Entry{}, fmt.Errorf("重命名后无法读取属性：%w", err)
	}
	return entryFromFileInfo(dst, newName, fi), nil
}

// DeletePaths removes files or directories safely, refusing protected paths.
func DeletePaths(paths []string) ([]string, map[string]string) {
	deleted := make([]string, 0, len(paths))
	failed := make(map[string]string)
	for _, raw := range paths {
		clean := normalizeAbsPath(raw)
		if clean == "" || isProtectedPath(clean) {
			failed[raw] = "系统目录或磁盘不允许删除"
			continue
		}
		if _, err := os.Lstat(clean); err != nil {
			failed[raw] = "文件或文件夹不存在"
			continue
		}
		if err := os.RemoveAll(clean); err != nil {
			failed[raw] = err.Error()
			continue
		}
		deleted = append(deleted, raw)
	}
	return deleted, failed
}

// WalkDir recursively enumerates non-symlink directories and regular files under rootPath.
func WalkDir(rawPath string, maxFiles int, maxBytes int64) (WalkResult, error) {
	if maxFiles <= 0 {
		maxFiles = DefaultMaxWalkFiles
	}
	if maxBytes <= 0 {
		maxBytes = DefaultMaxWalkBytes
	}
	clean := normalizeAbsPath(rawPath)
	if clean == "" || isDriveRoot(clean) {
		return WalkResult{}, fmt.Errorf("不支持直接传输整个磁盘根目录")
	}
	fi, err := os.Lstat(clean)
	if err != nil || !fi.IsDir() {
		return WalkResult{}, fmt.Errorf("待发送的文件夹不存在")
	}
	res := WalkResult{
		RootName: filepath.Base(clean),
		RootPath: clean,
	}
	if !safeEntryName(res.RootName, true) {
		return WalkResult{}, fmt.Errorf("文件夹名称不合法")
	}
	err = filepath.WalkDir(clean, func(p string, d fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if p == clean {
			return nil
		}
		if d.Type()&os.ModeSymlink != 0 {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		name := d.Name()
		if isHiddenTempFile(name) || !safeEntryName(name, true) {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		relOS, err := filepath.Rel(clean, p)
		if err != nil {
			return err
		}
		rel := filepath.ToSlash(relOS)
		if d.IsDir() {
			res.Dirs = append(res.Dirs, rel)
			return nil
		}
		info, err := d.Info()
		if err != nil || !info.Mode().IsRegular() {
			return nil
		}
		if len(res.Files) >= maxFiles {
			return fmt.Errorf("文件夹内文件数量超过上限（%d）", maxFiles)
		}
		res.TotalBytes += info.Size()
		if res.TotalBytes > maxBytes {
			return fmt.Errorf("文件夹总大小超过单次限制")
		}
		res.Files = append(res.Files, WalkFile{
			RelPath: rel,
			AbsPath: p,
			Size:    info.Size(),
			ModTime: info.ModTime().Unix(),
		})
		return nil
	})
	if err != nil {
		return WalkResult{}, err
	}
	return res, nil
}

// ValidateRelativePath verifies a slash-separated relative path (no empty or traversal segments).
func ValidateRelativePath(rel string) (string, error) {
	if rel == "" || strings.HasPrefix(rel, "/") || strings.Contains(rel, "\\") || strings.Contains(rel, ":") {
		return "", fmt.Errorf("相对路径无效")
	}
	parts := strings.Split(rel, "/")
	for _, seg := range parts {
		if !safeEntryName(seg, true) {
			return "", fmt.Errorf("路径包含非法文件名：%q", seg)
		}
	}
	return strings.Join(parts, "/"), nil
}

func entryFromFileInfo(absPath, name string, fi os.FileInfo) Entry {
	isDir := fi.IsDir()
	if isDir {
		return Entry{
			Name:      name,
			Path:      absPath,
			Kind:      "dir",
			TypeLabel: "文件夹",
			Size:      -1,
			ModTime:   fi.ModTime().Unix(),
			Mutable:   !isProtectedPath(absPath),
		}
	}
	typeLabel, ext := DescribeFileType(name, false)
	return Entry{
		Name:      name,
		Path:      absPath,
		Kind:      "file",
		TypeLabel: typeLabel,
		Ext:       ext,
		Size:      fi.Size(),
		ModTime:   fi.ModTime().Unix(),
		Mutable:   !isProtectedPath(absPath),
	}
}

func DescribeFileType(name string, isDir bool) (string, string) {
	if isDir {
		return "文件夹", ""
	}
	ext := strings.ToLower(filepath.Ext(name))
	switch ext {
	case ".crt", ".cer", ".pem", ".der", ".p12", ".pfx":
		return "证书", ext
	case ".pdf":
		return "PDF 文档", ext
	case ".zip", ".tar", ".gz", ".tgz", ".bz2", ".xz", ".7z", ".rar":
		return "压缩包", ext
	case ".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp", ".heic", ".svg", ".ico":
		return "图像", ext
	case ".mp4", ".mov", ".mkv", ".avi", ".webm", ".m4v":
		return "视频", ext
	case ".mp3", ".wav", ".flac", ".aac", ".m4a", ".ogg":
		return "音频", ext
	case ".txt", ".md", ".log", ".csv", ".json", ".yaml", ".yml", ".xml", ".ini", ".toml":
		return "文本文档", ext
	case ".doc", ".docx", ".pages":
		return "文稿", ext
	case ".xls", ".xlsx", ".numbers":
		return "表格", ext
	case ".ppt", ".pptx", ".key":
		return "演示文稿", ext
	case ".dmg", ".iso", ".img":
		return "磁盘映像", ext
	case ".exe", ".msi", ".app", ".pkg", ".deb", ".rpm":
		return "应用程序", ext
	case ".go", ".dart", ".swift", ".cpp", ".c", ".h", ".py", ".js", ".ts", ".rs", ".java", ".sh":
		return strings.ToUpper(strings.TrimPrefix(ext, ".")) + " 源码", ext
	case "":
		return "文件", ""
	default:
		return strings.ToUpper(strings.TrimPrefix(ext, ".")) + " 文件", ext
	}
}

func isHiddenTempFile(name string) bool {
	return strings.HasPrefix(name, ".openremote.") &&
		(strings.HasSuffix(name, ".part") || strings.HasSuffix(name, ".meta"))
}

func normalizeAbsPath(raw string) string {
	if raw == "" || raw == VirtualComputerPath {
		return ""
	}
	clean := filepath.Clean(raw)
	if !filepath.IsAbs(clean) {
		return ""
	}
	return clean
}

// PartPaths returns deterministic hidden temporary file and sidecar metadata paths
// inside targetDir for resumable file transfers.
func PartPaths(targetDir, taskKey string) (partPath, metaPath string) {
	sum := sha256.Sum256([]byte(taskKey))
	hexID := hex.EncodeToString(sum[:12])
	return filepath.Join(targetDir, ".openremote."+hexID+".part"), filepath.Join(targetDir, ".openremote."+hexID+".meta")
}

type partMeta struct {
	Size    int64 `json:"size"`
	ModTime int64 `json:"modTime"`
}

// OpenPartForWrite prepares a temporary file for receiving or resuming a transfer.
// When resume is true and sidecar metadata matches (size, modTime), it returns the
// existing valid byte offset so the sender can skip already written bytes.
func OpenPartForWrite(targetDir, taskKey string, size, modTime int64, resume bool) (file *os.File, offset int64, partPath, metaPath string, err error) {
	partPath, metaPath = PartPaths(targetDir, taskKey)
	if err = os.MkdirAll(targetDir, 0755); err != nil {
		return nil, 0, "", "", err
	}
	if resume {
		if info, err := os.Lstat(metaPath); err == nil && info.Mode().IsRegular() {
			raw, readErr := os.ReadFile(metaPath)
			if readErr != nil {
				return nil, 0, "", "", readErr
			}
			var meta partMeta
			if json.Unmarshal(raw, &meta) == nil && meta.Size == size && meta.ModTime == modTime {
				if fi, statErr := os.Lstat(partPath); statErr == nil && fi.Mode().IsRegular() && fi.Size() >= 0 && fi.Size() <= size {
					f, openErr := os.OpenFile(partPath, os.O_RDWR, 0644)
					if openErr == nil {
						if _, seekErr := f.Seek(fi.Size(), 0); seekErr == nil {
							return f, fi.Size(), partPath, metaPath, nil
						}
						_ = f.Close()
					}
				}
			}
		}
	}
	_ = os.Remove(partPath)
	_ = os.Remove(metaPath)
	metaBytes, _ := json.Marshal(partMeta{Size: size, ModTime: modTime})
	meta, err := os.OpenFile(metaPath, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return nil, 0, "", "", err
	}
	_, writeErr := meta.Write(metaBytes)
	if err = errors.Join(writeErr, meta.Close()); err != nil {
		_ = os.Remove(metaPath)
		return nil, 0, "", "", err
	}
	f, err := os.OpenFile(partPath, os.O_RDWR|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		_ = os.Remove(metaPath)
		return nil, 0, "", "", err
	}
	return f, 0, partPath, metaPath, nil
}

// ResolveDestTarget validates destDir and relPath and returns the destination
// parent directory and final base filename.
func ResolveDestTarget(destDir, relPath string) (targetDir, baseName string, err error) {
	if strings.TrimSpace(destDir) == "" || destDir == VirtualComputerPath {
		return "", "", fmt.Errorf("此视图下无法接收文件")
	}
	cleanDir := normalizeAbsPath(destDir)
	if cleanDir == "" {
		return "", "", fmt.Errorf("无效的接收目录")
	}
	info, statErr := os.Stat(cleanDir)
	if statErr != nil || !info.IsDir() {
		return "", "", fmt.Errorf("接收目录不存在")
	}
	validRel, err := ValidateRelativePath(relPath)
	if err != nil {
		return "", "", err
	}
	relativeName := filepath.FromSlash(validRel)
	parent := filepath.Dir(relativeName)
	current := cleanDir
	if parent != "." {
		for _, part := range strings.Split(parent, string(filepath.Separator)) {
			current = filepath.Join(current, part)
			fi, err := os.Lstat(current)
			if err != nil || !fi.IsDir() || fi.Mode()&os.ModeSymlink != 0 {
				return "", "", fmt.Errorf("接收目录不存在或包含符号链接")
			}
		}
	}
	return current, filepath.Base(relativeName), nil
}

// CommitPartFile atomically publishes a completed .part file into targetDir under baseName
// according to conflict policy ("rename", "overwrite", "skip").
func CommitPartFile(partPath, metaPath, targetDir, baseName string, modTime int64, conflict string) (savedPath, finalName string, skipped bool, err error) {
	cleanupMeta := func() {
		if metaPath != "" {
			_ = os.Remove(metaPath)
		}
	}
	if modTime > 0 {
		mt := time.Unix(modTime, 0)
		_ = os.Chtimes(partPath, mt, mt)
	}
	switch conflict {
	case "skip":
		candidate := filepath.Join(targetDir, baseName)
		if err = moveNoReplace(partPath, candidate); err != nil {
			if !errors.Is(err, fs.ErrExist) {
				return "", "", false, err
			}
			_ = os.Remove(partPath)
			cleanupMeta()
			return candidate, baseName, true, nil
		}
		cleanupMeta()
		return candidate, baseName, false, nil
	case "overwrite":
		candidate := filepath.Join(targetDir, baseName)
		if err = os.Rename(partPath, candidate); err != nil {
			return "", "", false, err
		}
		cleanupMeta()
		return candidate, baseName, false, nil
	default: // "rename"
		ext := filepath.Ext(baseName)
		stem := strings.TrimSuffix(baseName, ext)
		for dup := 0; dup < 1000; dup++ {
			name := baseName
			if dup != 0 {
				name = fmt.Sprintf("%s (%d)%s", stem, dup, ext)
			}
			candidate := filepath.Join(targetDir, name)
			if err = moveNoReplace(partPath, candidate); err != nil {
				if errors.Is(err, fs.ErrExist) {
					continue
				}
				return "", "", false, err
			}
			cleanupMeta()
			return candidate, name, false, nil
		}
		return "", "", false, fmt.Errorf("目标目录中存在过多同名文件")
	}
}

func safeEntryName(name string, allowDotfiles bool) bool {
	if len(name) == 0 || len(name) > 255 || name == "." || name == ".." {
		return false
	}
	if isHiddenTempFile(name) {
		return false
	}
	if !allowDotfiles && strings.HasPrefix(name, ".") {
		return false
	}
	if strings.TrimSpace(name) != name || strings.HasSuffix(name, ".") || strings.ContainsAny(name, `<>:"/\|?*`) {
		return false
	}
	for _, c := range name {
		if unicode.IsControl(c) || unicode.Is(unicode.Cf, c) {
			return false
		}
	}
	base, _, _ := strings.Cut(strings.ToUpper(name), ".")
	switch base {
	case "CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9":
		return false
	}
	return true
}
