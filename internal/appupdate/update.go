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
	"archive/zip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	pathpkg "path"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const stagePrefix = ".openremote-update-"

type plan struct {
	Executable string
	Previous   string
	Version    string
}

func Run(ctx context.Context, args []string, output io.Writer) error {
	if runtime.GOOS == "linux" {
		if len(args) == 4 && args[0] == "relaunch" {
			pid, err := strconv.Atoi(args[2])
			if err == nil && pid > 0 {
				return relaunchAfterExit(ctx, args[1], pid, args[3])
			}
		}
		return errors.New("invalid update command")
	}
	if runtime.GOOS != "darwin" && runtime.GOOS != "windows" {
		return errors.New("desktop updates are unavailable on this platform")
	}
	if len(args) != 4 && len(args) != 5 {
		return errors.New("invalid update command")
	}
	switch args[0] {
	case "stage":
		if len(args) != 5 {
			break
		}
		dir, err := stage(args[1], args[2], args[3], args[4])
		if err != nil {
			return err
		}
		return json.NewEncoder(output).Encode(dir)
	case "apply":
		if len(args) != 4 {
			break
		}
		pid, err := strconv.Atoi(args[2])
		if err == nil && pid > 0 {
			return apply(ctx, args[1], pid, args[3])
		}
	}
	return errors.New("invalid update command")
}

func stage(executable, archive, expected, version string) (dir string, err error) {
	executable, err = filepath.EvalSymlinks(executable)
	if err != nil {
		return "", err
	}
	root, err := installationRoot(executable)
	if err != nil {
		return "", err
	}
	digest, err := checksum(archive)
	if err != nil {
		return "", err
	}
	if !strings.EqualFold(expected, digest) {
		return "", errors.New("the update archive checksum does not match")
	}
	previous, err := checksum(executable)
	if err != nil {
		return "", err
	}
	dir, err = os.MkdirTemp(filepath.Dir(root), stagePrefix)
	if err != nil {
		return "", err
	}
	staging := dir
	defer func() {
		if err != nil {
			_ = os.RemoveAll(staging)
		}
	}()
	payload := filepath.Join(dir, "payload")
	if err = unpack(archive, payload, runtime.GOOS == "darwin"); err != nil {
		return "", err
	}
	if err = validate(executable, payload, version); err != nil {
		return "", err
	}
	if err = preflight(executable); err != nil {
		return "", err
	}
	data, err := json.Marshal(plan{Executable: executable, Previous: previous, Version: version})
	if err != nil {
		return "", err
	}
	if err = os.WriteFile(filepath.Join(dir, "plan.json"), data, 0600); err != nil {
		return "", err
	}
	return dir, nil
}

func apply(ctx context.Context, dir string, pid int, download string) error {
	data, err := os.ReadFile(filepath.Join(dir, "plan.json"))
	if err != nil {
		return err
	}
	var staged plan
	if err := json.Unmarshal(data, &staged); err != nil {
		return err
	}
	root, err := installationRoot(staged.Executable)
	if err != nil {
		return err
	}
	if filepath.Dir(dir) != filepath.Dir(root) || !strings.HasPrefix(filepath.Base(dir), stagePrefix) {
		return errors.New("invalid update staging path")
	}
	ctx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()
	if err := waitForExit(ctx, pid); err != nil {
		// The app is still running, so the downloaded archive can be tried again.
		_ = os.RemoveAll(dir)
		return err
	}
	payload := filepath.Join(dir, "payload")
	err = func() error {
		actual, err := checksum(staged.Executable)
		if err != nil {
			return err
		}
		if actual != staged.Previous {
			return errors.New("the installation changed while the update was staged")
		}
		if err := validate(staged.Executable, payload, staged.Version); err != nil {
			return err
		}
		return replace(staged.Executable, payload, func() error {
			return relaunch(staged.Executable, download, false)
		})
	}()
	if err == nil {
		return os.RemoveAll(dir)
	}
	// Keep the staging directory if recovery itself failed, so the original
	// installation files can be restored. Relaunch the previous app if possible.
	if !errors.Is(err, errRecovery) {
		_ = os.RemoveAll(dir)
	}
	return errors.Join(err, relaunch(staged.Executable, download, true))
}

var errRecovery = errors.New("update rollback needs recovery")

func checksum(path string) (string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer file.Close()
	hash := sha256.New()
	if _, err := io.Copy(hash, file); err != nil {
		return "", err
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}

func unpack(archive, dest string, allowSymlinks bool) error {
	reader, err := zip.OpenReader(archive)
	if err != nil {
		return err
	}
	defer reader.Close()
	if len(reader.File) > 50000 {
		return errors.New("too many files in the update archive")
	}
	if err := os.Mkdir(dest, 0700); err != nil {
		return err
	}
	dest, err = filepath.EvalSymlinks(dest)
	if err != nil {
		return err
	}
	var links []struct{ path, target string }
	var total uint64
	seen := make(map[string]bool)
	for _, item := range reader.File {
		name := strings.TrimSuffix(item.Name, "/")
		if !fs.ValidPath(name) || name == "." || strings.ContainsAny(name, "\\:\x00") {
			return fmt.Errorf("invalid path in the update archive: %q", name)
		}
		// AppleDouble files carry macOS metadata and would break the bundle's signature.
		if name == "__MACOSX" || strings.HasPrefix(name, "__MACOSX/") || strings.HasPrefix(pathpkg.Base(name), "._") {
			continue
		}
		relative, err := filepath.Localize(name)
		if err != nil {
			return err
		}
		key := strings.ToLower(name)
		if seen[key] {
			return fmt.Errorf("duplicate update archive entry: %q", name)
		}
		seen[key] = true
		path := filepath.Join(dest, relative)
		if item.UncompressedSize64 > 2<<30-total {
			return errors.New("the expanded update archive is too large")
		}
		total += item.UncompressedSize64
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			return err
		}
		switch mode := item.Mode(); {
		case mode.IsDir():
			if err := os.MkdirAll(path, 0755); err != nil {
				return err
			}
		case mode.IsRegular():
			if err := extractFile(item, path, mode.Perm()|0600); err != nil {
				return err
			}
		case mode&os.ModeSymlink != 0 && allowSymlinks:
			if item.UncompressedSize64 > 4096 {
				return errors.New("invalid symbolic link in update archive")
			}
			input, err := item.Open()
			if err != nil {
				return err
			}
			data, err := io.ReadAll(input)
			input.Close()
			target := string(data)
			if err != nil || target == "" || filepath.IsAbs(target) || !inside(dest, filepath.Join(filepath.Dir(path), target)) {
				return errors.New("symbolic link escapes the update bundle")
			}
			links = append(links, struct{ path, target string }{path, target})
		default:
			return fmt.Errorf("unsupported update archive entry: %q", name)
		}
	}
	// Write links after all ordinary files and directories, so no file can
	// be extracted through one. Verify chained framework links as well.
	for _, link := range links {
		if err := os.Symlink(link.target, link.path); err != nil {
			return err
		}
	}
	for _, link := range links {
		target, err := filepath.EvalSymlinks(link.path)
		if err != nil || !inside(dest, target) {
			return errors.New("invalid symbolic link in the update bundle")
		}
	}
	return nil
}

func extractFile(item *zip.File, path string, mode fs.FileMode) error {
	input, err := item.Open()
	if err != nil {
		return err
	}
	defer input.Close()
	file, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, mode)
	if err != nil {
		return err
	}
	_, err = io.Copy(file, input)
	return errors.Join(err, file.Close())
}

func inside(root, path string) bool {
	relative, err := filepath.Rel(root, path)
	return err == nil && filepath.IsLocal(relative)
}

func restartEnvironment(download string, failed bool) []string {
	env := []string{"OPENREMOTE_UPDATE_CLEANUP=" + download}
	for _, item := range os.Environ() {
		if !strings.HasPrefix(item, "OPENREMOTE_UPDATE_CLEANUP=") && !strings.HasPrefix(item, "OPENREMOTE_UPDATE_FAILED=") {
			env = append(env, item)
		}
	}
	if failed {
		env = append(env, "OPENREMOTE_UPDATE_FAILED=1")
	}
	return env
}
