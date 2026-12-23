// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package filetransfer

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
)

func TestVirtualComputerAndRealDirOperations(t *testing.T) {
	v, err := ListDir(VirtualComputerPath)
	if err != nil {
		t.Fatalf("ListDir virtual: %v", err)
	}
	if !v.IsVirtual || v.Writable || v.DisplayPath != "此电脑" {
		t.Fatalf("unexpected virtual dir metadata: %+v", v)
	}
	for _, e := range v.Entries {
		if e.Mutable {
			t.Fatalf("virtual entry %q should not be mutable", e.Name)
		}
	}

	if _, err := MakeDir(VirtualComputerPath, "NewFolder"); err == nil {
		t.Fatal("MakeDir succeeded on virtual root")
	}

	root := t.TempDir()
	// Hidden temp files must not show up in listings.
	part, meta := PartPaths(root, "k1")
	if err := os.WriteFile(part, []byte("partial"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(meta, []byte(`{}`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte("*.part\n"), 0644); err != nil {
		t.Fatal(err)
	}

	created, err := MakeDir(root, "Alpha")
	if err != nil {
		t.Fatalf("MakeDir: %v", err)
	}
	if !created.Mutable || created.Kind != "dir" {
		t.Fatalf("unexpected created dir: %+v", created)
	}

	if _, err := MakeDir(root, "CON"); err == nil {
		t.Fatal("reserved name CON allowed")
	}

	list, err := ListDir(root)
	if err != nil {
		t.Fatalf("ListDir: %v", err)
	}
	if !list.Writable || list.IsVirtual || len(list.Entries) != 2 {
		t.Fatalf("unexpected real list: %+v", list)
	}
	if list.Entries[0].Name != "Alpha" || list.Entries[1].Name != ".gitignore" {
		t.Fatalf("unexpected sort/entries: %+v", list.Entries)
	}

	renamed, err := RenameEntry(created.Path, "Beta")
	if err != nil {
		t.Fatalf("RenameEntry: %v", err)
	}
	if renamed.Name != "Beta" {
		t.Fatalf("expected Beta, got %q", renamed.Name)
	}

	// Put nested file and empty dir inside Beta to test WalkDir + DeletePaths.
	subEmpty := filepath.Join(renamed.Path, "empty")
	if err := os.Mkdir(subEmpty, 0755); err != nil {
		t.Fatal(err)
	}
	fileA := filepath.Join(renamed.Path, "hello.txt")
	if err := os.WriteFile(fileA, []byte("hello world"), 0644); err != nil {
		t.Fatal(err)
	}

	walk, err := WalkDir(renamed.Path, 0, 0)
	if err != nil {
		t.Fatalf("WalkDir: %v", err)
	}
	if walk.RootName != "Beta" || len(walk.Dirs) != 1 || walk.Dirs[0] != "empty" || len(walk.Files) != 1 || walk.TotalBytes != 11 {
		t.Fatalf("unexpected WalkResult: %+v", walk)
	}

	deleted, failed := DeletePaths([]string{renamed.Path, VirtualComputerPath, "/"})
	if len(deleted) != 1 || deleted[0] != renamed.Path {
		t.Fatalf("unexpected deleted: %v", deleted)
	}
	if len(failed) != 2 {
		t.Fatalf("expected 2 protected path failures, got %v", failed)
	}
	if _, err := os.Stat(renamed.Path); !os.IsNotExist(err) {
		t.Fatalf("Beta still exists after delete: %v", err)
	}
}

func TestOpenPartResumeAndCommitConflicts(t *testing.T) {
	dir := t.TempDir()
	// Simulate partial write of 10-byte file with 4 bytes already on disk.
	f, off, part, meta, err := OpenPartForWrite(dir, "task-1", 10, 1700000000, false)
	if err != nil || off != 0 {
		t.Fatalf("initial OpenPartForWrite: off=%d err=%v", off, err)
	}
	if _, err := f.Write([]byte("abcd")); err != nil {
		t.Fatal(err)
	}
	_ = f.Close()

	// Resume with matching metadata should return offset 4.
	f, off, part, meta, err = OpenPartForWrite(dir, "task-1", 10, 1700000000, true)
	if err != nil || off != 4 {
		t.Fatalf("resumed OpenPartForWrite: off=%d err=%v", off, err)
	}
	if _, err := f.Write([]byte("efghij")); err != nil {
		t.Fatal(err)
	}
	_ = f.Close()

	// Pre-create report.txt to exercise conflict=rename.
	if err := os.WriteFile(filepath.Join(dir, "report.txt"), []byte("old"), 0644); err != nil {
		t.Fatal(err)
	}
	saved, finalName, skipped, err := CommitPartFile(part, meta, dir, "report.txt", 1700000000, "rename")
	if err != nil || skipped || finalName != "report (1).txt" {
		t.Fatalf("CommitPartFile rename: saved=%q name=%q skipped=%v err=%v", saved, finalName, skipped, err)
	}
	got, _ := os.ReadFile(saved)
	if !bytes.Equal(got, []byte("abcdefghij")) {
		t.Fatalf("unexpected file bytes: %q", got)
	}
	if _, err := os.Stat(meta); !os.IsNotExist(err) {
		t.Fatalf("meta file not cleaned up: %v", err)
	}

	// Resume mismatch (mtime changed) must restart at 0.
	f2, off2, p2, m2, err := OpenPartForWrite(dir, "task-2", 5, 1700000001, true)
	if err != nil || off2 != 0 {
		t.Fatal(err)
	}
	_, _ = f2.Write([]byte("12"))
	_ = f2.Close()
	f3, off3, _, _, err := OpenPartForWrite(dir, "task-2", 5, 1700000002, true)
	if err != nil || off3 != 0 {
		t.Fatalf("expected offset 0 on mtime mismatch, got %d err=%v", off3, err)
	}
	_ = f3.Close()
	_ = os.Remove(p2)
	_ = os.Remove(m2)
}

func TestMakeDirConflictPolicies(t *testing.T) {
	root := t.TempDir()
	if _, err := MakeDir(root, "Bundle"); err != nil {
		t.Fatal(err)
	}
	if _, err := MakeDir(root, "Bundle"); err == nil {
		t.Fatal("strict MakeDir reused an existing folder")
	}
	renamed, err := makeDir(root, "Bundle", "rename")
	if err != nil || renamed.Name != "Bundle (1)" {
		t.Fatalf("rename: %+v err=%v", renamed, err)
	}
	merged, err := makeDir(root, "Bundle", "overwrite")
	if err != nil || merged.Name != "Bundle" || merged.Path != filepath.Join(root, "Bundle") {
		t.Fatalf("overwrite should reuse the folder: %+v err=%v", merged, err)
	}
	if err := os.WriteFile(filepath.Join(root, "plain"), []byte("x"), 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := makeDir(root, "plain", "overwrite"); err == nil {
		t.Fatal("overwrite merged a folder into a regular file")
	}
	if folderConflict("overwrite") != "overwrite" || folderConflict("skip") != "rename" || folderConflict("") != "rename" {
		t.Fatal("unexpected folder conflict mapping")
	}
}
