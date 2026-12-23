// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

// hostTrace logs, once a second, how long video frames spend between the
// capture pipe and pion (WriteSample) and the pacer's backlog. It also records
// rate decisions under OPENREMOTE_TRACE (agent.log).
var hostTrace = newTrace()

type trace struct {
	mu      sync.Mutex
	file    *os.File
	window  time.Time
	delays  []float64
	bytes   int
	backlog int64
	target  int
	gcc     int
	loss    int
}

func newTrace() *trace {
	dir := os.Getenv("OPENREMOTE_TRACE")
	if dir == "" {
		return &trace{}
	}
	file, err := os.OpenFile(filepath.Join(dir, "agent.log"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return &trace{}
	}
	return &trace{file: file, window: time.Now()}
}

func (t *trace) enabled() bool { return t.file != nil }

func (t *trace) rateUpdate(now time.Time, rtt *rttWindow, estimate, encoded, target, sent, loss int, queued int64, curRTT, peakRTT time.Duration, change bool) {
	fmt.Fprintf(t.file, "%.3f rate gcc=%d base=%d target=%d sent=%d loss=%d queue=%d rtt=%d/%d/%d change=%t\n",
		float64(now.UnixMilli())/1000, estimate, encoded, target, sent, loss, queued,
		rtt.min(now).Milliseconds(), curRTT.Milliseconds(), peakRTT.Milliseconds(), change)
}

func (t *trace) add(delay time.Duration, size int, backlog int64, target, estimate, loss int) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.delays = append(t.delays, float64(delay.Microseconds())/1000)
	t.bytes += size
	t.backlog = max(t.backlog, backlog)
	t.target, t.gcc, t.loss = target, estimate, loss
	if time.Since(t.window) < time.Second {
		return
	}
	sort.Float64s(t.delays)
	n := len(t.delays)
	sum := 0.0
	for _, d := range t.delays {
		sum += d
	}
	fmt.Fprintf(t.file, "%.3f agent n%d avg%.1f p90 %.1f max%.1f kbit%d backlogmax%d target%d gcc%d loss%d\n", float64(time.Now().UnixMilli())/1000, n,
		sum/float64(n), t.delays[min(n-1, n*9/10)], t.delays[n-1], t.bytes*8/1000, t.backlog, t.target/1000, t.gcc/1000, t.loss)
	t.window, t.delays, t.bytes, t.backlog = time.Now(), t.delays[:0], 0, 0
}

func (t *trace) senderAction(action, format string, args ...any) {
	t.mu.Lock()
	defer t.mu.Unlock()
	fmt.Fprintf(t.file, "%.6f sender_action %s %s\n", float64(time.Now().UnixMicro())/1e6, action, fmt.Sprintf(format, args...))
}
