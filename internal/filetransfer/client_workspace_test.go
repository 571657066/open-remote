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
	"os"
	"path/filepath"
	"testing"
)

func TestMobileFileWorkspace(t *testing.T) {
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	other, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "external-link")
	for _, tc := range []struct {
		name string
		cmd  ClientCommand
		ok   bool
	}{
		{"maps virtual root", ClientCommand{Kind: "local_list", Path: VirtualComputerPath}, true},
		{"root supports downloads", ClientCommand{Kind: "enqueue", Direction: TaskDirectionDownload, DestDir: root}, true},
		{"root cannot be removed", ClientCommand{Kind: "local_delete", Paths: []string{root}}, false},
		{"cannot browse neighboring data", ClientCommand{Kind: "local_list", Path: other}, false},
		{"cannot upload neighboring data via a symlink", ClientCommand{Kind: "enqueue", Direction: TaskDirectionUpload, Items: []EnqueueItem{{Path: link}}}, false},
		{"remote paths are evaluated on the other host", ClientCommand{Kind: "remote_list", Path: `C:\documents`}, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if len(tc.cmd.Items) == 1 && tc.cmd.Items[0].Path == link {
				if err := os.Symlink(other, link); err != nil {
					t.Skipf("symlink unavailable: %v", err)
				}
			}
			err := restrictClientPaths(root, &tc.cmd)
			if (err == nil) != tc.ok {
				t.Fatalf("restrictClientPaths: %v, allowed=%t", err, tc.ok)
			}
			if tc.cmd.Kind == "local_list" && tc.ok && tc.cmd.Path != root {
				t.Fatalf("local path %q, expected %q", tc.cmd.Path, root)
			}
		})
	}
}
