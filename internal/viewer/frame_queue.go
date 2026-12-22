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

package viewer

import (
	"sync"
	"time"
)

// How far the decoder may fall behind the network before the viewer gives up
// the queued pictures and asks for a new reference.
const decoderBacklogLimit = 750 * time.Millisecond

type queuedFrame struct {
	data          []byte
	first, queued time.Time
}

// frameQueue keeps a slow decoder from stopping the RTP reader. When it did,
// packets waited in the socket buffer, TWCC reported them missing and then the
// buffer overflowed, so GCC cut a 440 Mbps LAN to 4 Mbps.
type frameQueue struct {
	mu     sync.Mutex
	ready  *sync.Cond
	frames []queuedFrame
	closed bool
	done   chan struct{}
}

func newFrameQueue(emit func([]byte, time.Time)) *frameQueue {
	q := &frameQueue{done: make(chan struct{})}
	q.ready = sync.NewCond(&q.mu)
	go func() {
		defer close(q.done)
		for {
			q.mu.Lock()
			for len(q.frames) == 0 && !q.closed {
				q.ready.Wait()
			}
			if q.closed {
				q.mu.Unlock()
				return
			}
			next := q.frames[0]
			q.frames[0] = queuedFrame{}
			q.frames = q.frames[1:]
			q.mu.Unlock()
			emit(next.data, next.first)
		}
	}()
	return q
}

// push reports false when it dropped the backlog: later pictures then need a
// key picture.
func (q *frameQueue) push(now time.Time, data []byte, first time.Time) bool {
	q.mu.Lock()
	defer q.mu.Unlock()
	if len(q.frames) > 0 && now.Sub(q.frames[0].queued) > decoderBacklogLimit {
		q.frames = nil
		return false
	}
	q.frames = append(q.frames, queuedFrame{data, first, now})
	q.ready.Signal()
	return true
}

// close drops what is left and waits for the picture being written.
func (q *frameQueue) close() {
	q.mu.Lock()
	q.closed = true
	q.ready.Signal()
	q.mu.Unlock()
	<-q.done
}
