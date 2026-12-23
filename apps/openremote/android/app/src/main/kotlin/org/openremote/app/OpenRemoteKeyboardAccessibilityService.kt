// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
