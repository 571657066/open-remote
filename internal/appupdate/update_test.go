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
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestUnpackUpdateArchive(t *testing.T) {
	type file struct {
		name, contents string
		mode           os.FileMode
	}
	for _, tc := range []struct {
		name  string
		files []file
		links bool
		valid bool
	}{
		{"regular files", []file{{"data/app", "payload", 0644}}, false, true},
		{"AppleDouble metadata", []file{{"data/app", "payload", 0644}, {"data/._app", "metadata", 0644}}, false, true},
		{"parent traversal", []file{{"../payload", "outside", 0644}}, false, false},
		{"case collision", []file{{"App", "first", 0644}, {"app", "second", 0644}}, false, false},
		{"relative framework link", []file{
			{"Framework/Versions/A/Framework", "payload", 0755},
			{"Framework/Versions/Current", "A", os.ModeSymlink | 0777},
			{"Framework/Framework", "Versions/Current/Framework", os.ModeSymlink | 0777},
		}, true, true},
		{"symbolic link escapes", []file{{"link", "../outside", os.ModeSymlink | 0777}}, true, false},
		{"Windows symbolic link", []file{{"link", "file", os.ModeSymlink | 0777}}, false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if runtime.GOOS == "windows" && tc.links && tc.valid {
				t.Skip("Windows does not allow update bundles with framework symlinks")
			}
			dir := t.TempDir()
			path := filepath.Join(dir, "release.zip")
			out, err := os.Create(path)
			if err != nil {
				t.Fatal(err)
			}
			archive := zip.NewWriter(out)
			for _, entry := range tc.files {
				header := &zip.FileHeader{Name: entry.name}
				header.SetMode(entry.mode)
				writer, err := archive.CreateHeader(header)
				if err != nil {
					t.Fatal(err)
				}
				if _, err := writer.Write([]byte(entry.contents)); err != nil {
					t.Fatal(err)
				}
			}
			if err := archive.Close(); err != nil {
				t.Fatal(err)
			}
			if err := out.Close(); err != nil {
				t.Fatal(err)
			}
			dest := filepath.Join(dir, "staged")
			err = unpack(path, dest, tc.links)
			if (err == nil) != tc.valid {
				t.Fatalf("unpack returned %v; want valid=%t", err, tc.valid)
			}
			if _, err := os.Lstat(filepath.Join(dest, "data", "._app")); !os.IsNotExist(err) {
				t.Fatalf("AppleDouble file was unpacked: %v", err)
			}
			if tc.valid && tc.links {
				data, err := os.ReadFile(filepath.Join(dest, "Framework", "Framework"))
				if err != nil || string(data) != "payload" {
					t.Fatalf("framework link did not resolve: %q, %v", data, err)
				}
			}
		})
	}
}
