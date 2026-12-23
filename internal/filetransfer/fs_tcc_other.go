// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build !darwin

package filetransfer

import (
	"errors"
	"os"
)

func listDirForHost(rawPath string) (ListResult, error) {
	return ListDir(rawPath)
}

func walkDirForHost(rawPath string, maxFiles int, maxBytes int64) (WalkResult, error) {
	return WalkDir(rawPath, maxFiles, maxBytes)
}

func openFileForHost(clean string) (*os.File, error) {
	f, err := os.Open(clean)
	if err != nil {
		return nil, errors.New("无法打开远端文件")
	}
	return f, nil
}
