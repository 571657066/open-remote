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

import android.os.Handler
import android.os.Looper
import java.io.File
import java.util.concurrent.Executors

internal class RemoteFiles(server: String, workspace: File, terminal: Boolean = false, private val event: (String?) -> Unit) {
    private val queue = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var active = true
    private val handle: Long

    init {
        check(OpenRemoteViewerCore.loaded) { "helper_missing" }
        check(terminal || workspace.isDirectory || workspace.mkdirs()) { "workspace_missing" }
        handle = OpenRemoteViewerCore.nativeStart(server, if (terminal) "terminal" else "files:${workspace.canonicalPath}", object : OpenRemoteViewerCore.FrameListener {
            override fun onFrame(kind: Int, data: ByteArray?) {
                val body = data?.toString(Charsets.UTF_8)
                main.post {
                    if (active) {
                        if (kind == OpenRemoteViewerCore.KIND_ENDED) {
                            active = false
                            queue.shutdown()
                            event(null)
                        } else if (kind == OpenRemoteViewerCore.KIND_COMMAND && body != null) event(body)
                    }
                }
            }
        })
        check(handle > 0) { "start_failed" }
    }

    fun send(body: String) {
        if (!active) return
        queue.execute { checkSend(body.toByteArray(Charsets.UTF_8)) }
    }

    private fun checkSend(body: ByteArray) {
        if (OpenRemoteViewerCore.nativeSend(handle, body)) return
        main.post { if (active) { stop(); event(null) } }
    }

    fun stop() {
        if (!active) return
        active = false
        queue.execute { OpenRemoteViewerCore.nativeStop(handle) }
        queue.shutdown()
    }
}
