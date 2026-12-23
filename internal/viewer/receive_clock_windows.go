// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package viewer

import (
	"sync"
	"syscall"
	"unsafe"
)

var receiveQPC = syscall.NewLazyDLL("kernel32.dll").NewProc("QueryPerformanceCounter")
var receiveQPF = syscall.NewLazyDLL("kernel32.dll").NewProc("QueryPerformanceFrequency")
var receiveFrequency int64
var receiveFrequencyOnce sync.Once

func localMonotonicNS() int64 {
	receiveFrequencyOnce.Do(func() { receiveQPF.Call(uintptr(unsafe.Pointer(&receiveFrequency))) })
	var ticks int64
	ok, _, _ := receiveQPC.Call(uintptr(unsafe.Pointer(&ticks)))
	if ok == 0 || receiveFrequency <= 0 || ticks < 0 {
		return 0
	}
	return ticks/receiveFrequency*1_000_000_000 + ticks%receiveFrequency*1_000_000_000/receiveFrequency
}
