// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package filetransfer

import (
	"fmt"
	"path/filepath"
	"strings"
)

// A mobile client only exposes its dedicated file workspace. The remote side's
// paths belong to a separate machine and must not be resolved on the client.
func restrictClientPaths(root string, cmd *ClientCommand) error {
	if root == "" {
		return nil
	}
	valid := func(path string, canUseRoot bool) bool {
		if !filepath.IsAbs(path) {
			return false
		}
		actual, err := filepath.EvalSymlinks(path)
		if err != nil {
			return false
		}
		rel, err := filepath.Rel(root, actual)
		return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) && (canUseRoot || rel != ".")
	}
	ok := true
	switch cmd.Kind {
	case "local_list":
		if cmd.Path == "" || cmd.Path == VirtualComputerPath {
			cmd.Path = root
		}
		ok = valid(cmd.Path, true)
	case "local_mkdir":
		ok = valid(cmd.ParentPath, true)
	case "local_rename":
		ok = valid(cmd.Path, false)
	case "local_delete":
		for _, path := range cmd.Paths {
			ok = ok && valid(path, false)
		}
	case "enqueue":
		if cmd.Direction == TaskDirectionDownload {
			ok = valid(cmd.DestDir, true)
		} else {
			for _, item := range cmd.Items {
				ok = ok && valid(item.Path, false)
			}
		}
	}
	if !ok {
		return fmt.Errorf("local path is outside the file transfer folder")
	}
	return nil
}
