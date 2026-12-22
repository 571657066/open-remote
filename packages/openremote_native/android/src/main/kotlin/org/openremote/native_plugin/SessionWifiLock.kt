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

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log

/** One owner per session so ending a viewer cannot release another session's lock. */
internal class SessionWifiLock(context: Context) {
    private val app = context.applicationContext
    private var lock: WifiManager.WifiLock? = null

    @Suppress("DEPRECATION")
    fun setActive(active: Boolean) {
        if (active == (lock != null)) return
        try {
            if (active) {
                val wifi = app.getSystemService(WifiManager::class.java) ?: return
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                lock = wifi.createWifiLock(mode, "OpenRemote:session").apply { acquire() }
            } else {
                lock?.release()
                lock = null
            }
        } catch (e: RuntimeException) {
            // A missing or restricted Wi-Fi service must not abort the session.
            Log.w("OpenRemote", "Could not change session Wi-Fi lock", e)
        }
    }
}
