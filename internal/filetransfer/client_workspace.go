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
