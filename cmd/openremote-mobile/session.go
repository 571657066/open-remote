// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package main

import (
	"strings"
	"sync"
	"sync/atomic"

	"github.com/pepedd864/open-remote/internal/mobileviewer"
)

var (
	nextSessionID atomic.Int64
	sessionsMu    sync.Mutex
	sessions      = map[int64]*mobileviewer.Session{}
)

// startSession is shared by the C and JNI entry points. Hold the registry lock
// until the session is stored so an early KindEnded cannot leave a stale handle.
func startSession(origin, mode string, deliver mobileviewer.FrameFunc) int64 {
	id := nextSessionID.Add(1)
	callback := func(kind byte, data []byte) {
		if kind == mobileviewer.KindEnded {
			sessionsMu.Lock()
			delete(sessions, id)
			sessionsMu.Unlock()
		}
		deliver(kind, data)
	}
	sessionsMu.Lock()
	defer sessionsMu.Unlock()
	var s *mobileviewer.Session
	if mode == "terminal" {
		s = mobileviewer.StartTerminal(origin, callback)
	} else if root, files := strings.CutPrefix(mode, "files:"); files {
		s = mobileviewer.StartFiles(origin, root, callback)
	} else {
		s = mobileviewer.Start(origin, mode, callback)
	}
	if s == nil {
		return 0
	}
	sessions[id] = s
	return id
}

func sendSession(id int64, raw []byte) bool {
	if len(raw) == 0 {
		return false
	}
	sessionsMu.Lock()
	s := sessions[id]
	sessionsMu.Unlock()
	return s != nil && s.Send(raw)
}

func stopSession(id int64) {
	sessionsMu.Lock()
	s := sessions[id]
	delete(sessions, id)
	sessionsMu.Unlock()
	if s != nil {
		s.Stop()
	}
}
