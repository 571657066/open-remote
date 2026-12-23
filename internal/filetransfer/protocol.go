// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
