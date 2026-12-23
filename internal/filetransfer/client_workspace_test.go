// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
