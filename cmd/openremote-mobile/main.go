// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
