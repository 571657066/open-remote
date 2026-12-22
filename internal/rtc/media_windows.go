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

package rtc

import (
	"log"
	"unsafe"

	"golang.org/x/sys/windows"
)

var wlan = windows.NewLazySystemDLL("wlanapi.dll")

// BeginWirelessMedia requests per-client WLAN settings. Never write back a
// snapshot of the aggregate state: other streaming clients may still be live.
func BeginWirelessMedia() func() {
	noop := func() {}
	open, closeHandle := wlan.NewProc("WlanOpenHandle"), wlan.NewProc("WlanCloseHandle")
	enum, free, set := wlan.NewProc("WlanEnumInterfaces"), wlan.NewProc("WlanFreeMemory"), wlan.NewProc("WlanSetInterface")
	for _, proc := range []*windows.LazyProc{open, closeHandle, enum, free, set} {
		if proc.Find() != nil {
			return noop
		}
	}
	var version uint32
	var handle windows.Handle
	if rc, _, _ := open.Call(2, 0, uintptr(unsafe.Pointer(&version)), uintptr(unsafe.Pointer(&handle))); rc != 0 {
		return noop
	}
	release := func() {
		closeHandle.Call(uintptr(handle), 0)
	}
	type info struct {
		guid        windows.GUID
		description [256]uint16
		state       uint32
	}
	var list *struct {
		count, index uint32
		first        info
	}
	if rc, _, _ := enum.Call(uintptr(handle), 0, uintptr(unsafe.Pointer(&list))); rc != 0 || list == nil {
		release()
		return noop
	}
	defer free.Call(uintptr(unsafe.Pointer(list)))
	const connected = 1
	const backgroundScan = 2
	const mediaStreaming = 3
	nics := unsafe.Slice(&list.first, list.count)
	for i := range nics {
		nic := &nics[i]
		if nic.state != connected {
			continue
		}
		request := func(op uintptr, v uint32) uintptr {
			rc, _, _ := set.Call(uintptr(handle), uintptr(unsafe.Pointer(&nic.guid)), op, 4, uintptr(unsafe.Pointer(&v)), 0)
			return rc
		}
		media, scan := request(mediaStreaming, 1), request(backgroundScan, 0)
		if media != 0 || scan != 0 {
			log.Printf("WLAN streaming status=%d background scan status=%d", media, scan)
		}
	}
	return release
}
