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
