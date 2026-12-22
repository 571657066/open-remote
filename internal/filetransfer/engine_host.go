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
	"context"
)

func (e *PeerEngine) handleHostRequest(m CtrlMessage) {
	switch m.Kind {
	case "sys_info":
		info := GetSysInfo()
		_ = e.sendCtrl(CtrlMessage{Kind: "sys_info_resp", ReqID: m.ReqID, SysInfo: &info})
	case "list_dir":
		res, err := listDirForHost(m.Path)
		if err != nil {
			_ = e.sendCtrl(CtrlMessage{Kind: "list_dir_resp", ReqID: m.ReqID, Error: err.Error(), Done: true})
			return
		}
		if len(res.Entries) <= CtrlBatchEntries {
			_ = e.sendCtrl(CtrlMessage{Kind: "list_dir_resp", ReqID: m.ReqID, List: &res, Done: true})
			return
		}
		var batch []CtrlMessage
		for i := 0; i < len(res.Entries); i += CtrlBatchEntries {
			end := min(i+CtrlBatchEntries, len(res.Entries))
			chunk := ListResult{
				Path:        res.Path,
				DisplayPath: res.DisplayPath,
				ParentPath:  res.ParentPath,
				Writable:    res.Writable,
				IsVirtual:   res.IsVirtual,
				Entries:     res.Entries[i:end],
			}
			batch = append(batch, CtrlMessage{
				Kind:  "list_dir_resp",
				ReqID: m.ReqID,
				List:  &chunk,
				Done:  end == len(res.Entries),
			})
		}
		_ = e.sendCtrlBatched(batch)
	case "mkdir":
		entry, err := makeDir(m.ParentPath, m.Name, m.Conflict)
		if err != nil {
			_ = e.sendCtrl(CtrlMessage{Kind: "mkdir_resp", ReqID: m.ReqID, Error: err.Error()})
			return
		}
		_ = e.sendCtrl(CtrlMessage{Kind: "mkdir_resp", ReqID: m.ReqID, Entry: &entry})
	case "mkdir_tree":
		if err := MakeDirTree(m.ParentPath, m.Paths); err != nil {
			_ = e.sendCtrl(CtrlMessage{Kind: "mkdir_tree_resp", ReqID: m.ReqID, Error: err.Error()})
			return
		}
		_ = e.sendCtrl(CtrlMessage{Kind: "mkdir_tree_resp", ReqID: m.ReqID})
	case "rename":
		entry, err := RenameEntry(m.Path, m.NewName)
		if err != nil {
			_ = e.sendCtrl(CtrlMessage{Kind: "rename_resp", ReqID: m.ReqID, Error: err.Error()})
			return
		}
		_ = e.sendCtrl(CtrlMessage{Kind: "rename_resp", ReqID: m.ReqID, Entry: &entry})
	case "delete":
		deleted, failed := DeletePaths(m.Paths)
		_ = e.sendCtrl(CtrlMessage{Kind: "delete_resp", ReqID: m.ReqID, Deleted: deleted, Failed: failed})
	case "walk_dir":
		res, err := walkDirForHost(m.Path, 0, 0)
		if err != nil {
			_ = e.sendCtrl(CtrlMessage{Kind: "walk_dir_resp", ReqID: m.ReqID, Error: err.Error(), Done: true})
			return
		}
		if len(res.Dirs)+len(res.Files) <= CtrlBatchEntries {
			_ = e.sendCtrl(CtrlMessage{Kind: "walk_dir_resp", ReqID: m.ReqID, Walk: &res, Done: true})
			return
		}
		var batch []CtrlMessage
		dirIdx, fileIdx := 0, 0
		for {
			rem := CtrlBatchEntries
			var subDirs []string
			if dirIdx < len(res.Dirs) {
				take := min(rem, len(res.Dirs)-dirIdx)
				subDirs = res.Dirs[dirIdx : dirIdx+take]
				dirIdx += take
				rem -= take
			}
			var subFiles []WalkFile
			if rem > 0 && fileIdx < len(res.Files) {
				take := min(rem, len(res.Files)-fileIdx)
				subFiles = res.Files[fileIdx : fileIdx+take]
				fileIdx += take
			}
			done := dirIdx >= len(res.Dirs) && fileIdx >= len(res.Files)
			chunk := WalkResult{
				RootName:   res.RootName,
				RootPath:   res.RootPath,
				Dirs:       subDirs,
				Files:      subFiles,
				TotalBytes: res.TotalBytes,
			}
			batch = append(batch, CtrlMessage{
				Kind:  "walk_dir_resp",
				ReqID: m.ReqID,
				Walk:  &chunk,
				Done:  done,
			})
			if done {
				break
			}
		}
		_ = e.sendCtrlBatched(batch)
	case "tx_pull":
		e.handleHostPull(m)
	}
}

func (e *PeerEngine) handleHostPull(m CtrlMessage) {
	clean := normalizeAbsPath(m.RemotePath)
	if clean == "" || isDriveRoot(clean) {
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_pull_resp", ReqID: m.ReqID, TransferID: m.TransferID, Error: "不支持下载该路径"})
		return
	}
	f, err := openFileForHost(clean)
	if err != nil {
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_pull_resp", ReqID: m.ReqID, TransferID: m.TransferID, Error: err.Error()})
		return
	}
	fi, err := f.Stat()
	if err != nil || !fi.Mode().IsRegular() {
		_ = f.Close()
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_pull_resp", ReqID: m.ReqID, TransferID: m.TransferID, Error: "目标不是普通文件"})
		return
	}
	size := fi.Size()
	modTime := fi.ModTime().Unix()
	startOffset := int64(0)
	if m.Offset > 0 {
		if m.Offset <= size && size == m.Size && modTime == m.ModTime {
			startOffset = m.Offset
		} else {
			_ = f.Close()
			_ = e.sendCtrl(CtrlMessage{Kind: "tx_pull_resp", ReqID: m.ReqID, TransferID: m.TransferID, Error: "stale_resume"})
			return
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	e.mu.Lock()
	e.senders[m.TransferID] = &txActive{cancel: cancel}
	e.mu.Unlock()

	if err := e.sendCtrl(CtrlMessage{
		Kind:       "tx_pull_resp",
		ReqID:      m.ReqID,
		TransferID: m.TransferID,
		Size:       size,
		ModTime:    modTime,
		Offset:     startOffset,
	}); err != nil {
		cancel()
		_ = f.Close()
		e.mu.Lock()
		delete(e.senders, m.TransferID)
		e.mu.Unlock()
		return
	}

	go func() {
		defer cancel()
		defer f.Close()
		defer func() {
			e.mu.Lock()
			delete(e.senders, m.TransferID)
			e.mu.Unlock()
		}()
		shaHex, sendErr := e.streamFile(ctx, m.TransferID, f, startOffset, size, nil)
		if sendErr != nil {
			if ctx.Err() == nil {
				_ = e.sendCtrl(CtrlMessage{Kind: "tx_error", TransferID: m.TransferID, Error: sendErr.Error()})
			}
			return
		}
		_ = e.sendCtrl(CtrlMessage{Kind: "tx_finish", TransferID: m.TransferID, SHA256: shaHex})
	}()
}
