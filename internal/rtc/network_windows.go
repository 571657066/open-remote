// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package rtc

import (
	"context"
	"runtime"
	"unsafe"

	"golang.org/x/sys/windows"
)

// NewCallback slots are permanent. Reuse one trampoline across sessions,
// keeping the native callback context pinned until cancellation completes.
var addressChange = windows.NewCallback(func(data unsafe.Pointer, row, kind uintptr) uintptr {
	ch := (*chan struct{})(data)
	select {
	case *ch <- struct{}{}:
	default:
	}
	return 0
})

func networkChanges(ctx context.Context) <-chan struct{} {
	ch := make(chan struct{}, 1)
	var p runtime.Pinner
	p.Pin(&ch)
	var handle windows.Handle
	if windows.NotifyUnicastIpAddressChange(windows.AF_UNSPEC, addressChange, unsafe.Pointer(&ch), false, &handle) != nil {
		p.Unpin()
		return nil
	}
	go func() { <-ctx.Done(); windows.CancelMibChangeNotify2(handle); p.Unpin() }()
	return ch
}
