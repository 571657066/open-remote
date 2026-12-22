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
	"encoding/binary"
)

const (
	CtrlChannelLabel = "fs-ctrl-v2"
	DataChannelLabel = "fs-data-v2"

	SCTPMaxMessage      = 256 << 10
	ChunkSizeV2         = 64 << 10
	BufferHighWater     = 2 << 20
	BufferLowThreshold  = 512 << 10
	DataFrameHeaderSize = 12
	MaxCtrlMessageSize  = 240 << 10
	CtrlBatchEntries    = 400
)

type CtrlMessage struct {
	Kind  string `json:"kind"`
	ReqID string `json:"reqId,omitempty"`
	Error string `json:"error,omitempty"`

	// SysInfo
	SysInfo *SysInfo `json:"sysInfo,omitempty"`

	// Directory listing (batched when large)
	Path string      `json:"path,omitempty"`
	List *ListResult `json:"list,omitempty"`
	Done bool        `json:"done,omitempty"`

	// Mkdir / Rename / Delete
	ParentPath string            `json:"parentPath,omitempty"`
	Name       string            `json:"name,omitempty"`
	NewName    string            `json:"newName,omitempty"`
	Entry      *Entry            `json:"entry,omitempty"`
	Paths      []string          `json:"paths,omitempty"`
	Deleted    []string          `json:"deleted,omitempty"`
	Failed     map[string]string `json:"failed,omitempty"`

	// Walk directory (batched when large)
	Walk *WalkResult `json:"walk,omitempty"`

	// Transfer control
	TransferID uint32 `json:"txId,omitempty"`
	TaskKey    string `json:"taskKey,omitempty"`
	Direction  string `json:"direction,omitempty"` // "upload" | "download"
	RemotePath string `json:"remotePath,omitempty"`
	DestDir    string `json:"destDir,omitempty"`
	RelPath    string `json:"relPath,omitempty"`
	Size       int64  `json:"size,omitempty"`
	ModTime    int64  `json:"modTime,omitempty"`
	Offset     int64  `json:"offset,omitempty"`
	Resume     bool   `json:"resume,omitempty"`
	Conflict   string `json:"conflict,omitempty"` // "rename" | "overwrite" | "skip"
	SHA256     string `json:"sha256,omitempty"`
	SavedPath  string `json:"savedPath,omitempty"`
	FinalName  string `json:"finalName,omitempty"`
	Skipped    bool   `json:"skipped,omitempty"`
}

// EncodeDataFrame writes a binary fs-data-v2 frame into dst (reusing capacity if large enough).
func EncodeDataFrame(dst []byte, transferID uint32, offset uint64, payload []byte) []byte {
	need := DataFrameHeaderSize + len(payload)
	if cap(dst) < need {
		dst = make([]byte, need)
	} else {
		dst = dst[:need]
	}
	binary.BigEndian.PutUint32(dst[0:4], transferID)
	binary.BigEndian.PutUint64(dst[4:12], offset)
	copy(dst[DataFrameHeaderSize:], payload)
	return dst
}

// DecodeDataFrame extracts transferID, byte offset, and payload slice from a binary fs-data-v2 frame.
func DecodeDataFrame(raw []byte) (transferID uint32, offset uint64, payload []byte, ok bool) {
	if len(raw) <= DataFrameHeaderSize {
		return 0, 0, nil, false
	}
	transferID = binary.BigEndian.Uint32(raw[0:4])
	offset = binary.BigEndian.Uint64(raw[4:12])
	payload = raw[DataFrameHeaderSize:]
	if len(payload) > ChunkSizeV2 {
		return 0, 0, nil, false
	}
	return transferID, offset, payload, true
}
