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

/*
#include <stdint.h>
#include <stdlib.h>

typedef void (*openremote_frame_cb)(uintptr_t ctx, uint8_t kind, const uint8_t *data, int32_t length);

static inline void openremote_invoke_frame_cb(openremote_frame_cb cb, uintptr_t ctx, uint8_t kind, const uint8_t *data, int32_t length) {
	if (cb != NULL) {
		cb(ctx, kind, data, length);
	}
}
*/
import "C"

import "unsafe"
import "github.com/pepedd864/open-remote/internal/logging"

//export openremote_log_start
func openremote_log_start(dir *C.char) { logging.Start(C.GoString(dir), "mobile") }

//export openremote_viewer_start
func openremote_viewer_start(origin *C.char, codecs *C.char, cb C.openremote_frame_cb, ctx C.uintptr_t) C.int64_t {
	if origin == nil {
		return 0
	}
	originStr := C.GoString(origin)
	codecsStr := "h264"
	if codecs != nil {
		codecsStr = C.GoString(codecs)
	}
	return C.int64_t(startSession(originStr, codecsStr, func(kind byte, data []byte) {
		if len(data) == 0 {
			C.openremote_invoke_frame_cb(cb, ctx, C.uint8_t(kind), nil, 0)
			return
		}
		ptr := C.CBytes(data)
		defer C.free(ptr)
		C.openremote_invoke_frame_cb(cb, ctx, C.uint8_t(kind), (*C.uint8_t)(ptr), C.int32_t(len(data)))
	}))
}

//export openremote_viewer_send
func openremote_viewer_send(id C.int64_t, data *C.uint8_t, length C.int32_t) C.int32_t {
	if data == nil || length <= 0 {
		return 0
	}
	raw := C.GoBytes(unsafe.Pointer(data), C.int(length))
	if sendSession(int64(id), raw) {
		return 1
	}
	return 0
}

//export openremote_viewer_stop
func openremote_viewer_stop(id C.int64_t) {
	stopSession(int64(id))
}

func main() {}
