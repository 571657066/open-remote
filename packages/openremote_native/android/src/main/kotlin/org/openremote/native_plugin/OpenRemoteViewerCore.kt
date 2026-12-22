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

package org.openremote.native_plugin

/**
 * JNI bridge to the in-process Go `internal/viewer` shared library
 * (`libopenremote_viewer_core.so`, built by `scripts/build-android-core.sh`).
 */
internal object OpenRemoteViewerCore {
    const val KIND_ENDED = 0
    const val KIND_VIDEO = 1
    const val KIND_AUDIO = 2
    const val KIND_COMMAND = 3
    const val KIND_VIDEO_AV1 = 5
    const val KIND_VIDEO_TIMED = 8
    const val KIND_VIDEO_AV1_TIMED = 9
    const val KIND_VIDEO_MULTISCREEN = 10
    const val KIND_VIDEO_WINDOW = 11
    const val KIND_WINDOW_CONTROL = 12
    const val KIND_CLIPBOARD = 6

    val loaded: Boolean = try {
        System.loadLibrary("openremote_viewer_core")
        true
    } catch (_: UnsatisfiedLinkError) {
        false
    }

    @JvmStatic external fun nativeLogStart(directory: String)
    interface FrameListener {
        fun onFrame(kind: Int, data: ByteArray?)
    }

    @JvmStatic
    external fun nativePrepareInitial(origin: String, network: Long)

    @JvmStatic
    external fun nativeStart(origin: String, codecs: String, listener: FrameListener): Long

    @JvmStatic
    external fun nativeSend(handle: Long, data: ByteArray): Boolean

    @JvmStatic
    external fun nativeStop(handle: Long)
}
