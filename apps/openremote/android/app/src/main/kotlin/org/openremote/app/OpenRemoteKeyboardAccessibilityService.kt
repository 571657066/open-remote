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

package org.openremote.app

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import android.view.InputDevice
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent

/**
 * Minimal opt-in AccessibilityService used solely to forward Android-reserved
 * external keyboard shortcuts (such as Alt+Tab or Meta/Win) to the remote host
 * while an Open Remote session is actively in the foreground.
 *
 * Never reads screen content, accessibility nodes, notifications, or text
 * fields, and never collects or transmits any local data.
 */
class OpenRemoteKeyboardAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        serviceRunning = true
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Intentionally empty: screen content is never inspected.
    }

    override fun onInterrupt() {
        // No-op.
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        val forwarder = activeForwarder ?: return false
        if (event.deviceId <= 0) return false
        val device = InputDevice.getDevice(event.deviceId)
        if (device == null || device.isVirtual) return false
        // Never swallow hardware volume, power, or headset media buttons.
        return when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP,
            KeyEvent.KEYCODE_VOLUME_DOWN,
            KeyEvent.KEYCODE_VOLUME_MUTE,
            KeyEvent.KEYCODE_POWER,
            KeyEvent.KEYCODE_SLEEP,
            KeyEvent.KEYCODE_WAKEUP,
            KeyEvent.KEYCODE_HEADSETHOOK,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> false
            else -> forwarder(event)
        }
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        serviceRunning = false
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        serviceRunning = false
        super.onDestroy()
    }

    companion object {
        @Volatile
        var serviceRunning: Boolean = false

        @Volatile
        var activeForwarder: ((KeyEvent) -> Boolean)? = null

        fun isEnabled(context: Context): Boolean {
            if (serviceRunning) return true
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
            ) ?: return false
            val target = ComponentName(
                context,
                OpenRemoteKeyboardAccessibilityService::class.java,
            )
            val flattened = target.flattenToString()
            val shortName = target.flattenToShortString()
            return enabled.split(':').any { entry ->
                entry.equals(flattened, ignoreCase = true) ||
                    entry.equals(shortName, ignoreCase = true)
            }
        }
    }
}
