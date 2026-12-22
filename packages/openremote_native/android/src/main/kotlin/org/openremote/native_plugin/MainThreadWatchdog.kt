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

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object MainThreadWatchdog : Application.ActivityLifecycleCallbacks {
    lateinit var directory: File
    private val main = Handler(Looper.getMainLooper())
    private val worker = Handler(HandlerThread("or-log", Process.THREAD_PRIORITY_BACKGROUND)
        .apply { start() }.looper)
    private var active = 0
    private var sent = -1L
    private var warned = false
    private var sampled = false
    private val origin = SystemClock.uptimeMillis()
    private val utc = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        .apply { timeZone = TimeZone.getTimeZone("UTC") }

    fun start(context: Context) {
        if (::directory.isInitialized) return
        directory = File(context.filesDir, "logs")
        (context.applicationContext as Application).registerActivityLifecycleCallbacks(this)
        val power = context.getSystemService(android.os.PowerManager::class.java)
        if (power != null) {
            val receiver = object : android.content.BroadcastReceiver() {
                override fun onReceive(context: Context, intent: android.content.Intent) {
                    val state = when (intent.action) {
                        android.content.Intent.ACTION_SCREEN_OFF -> "screen_off"
                        android.content.Intent.ACTION_SCREEN_ON -> "screen_on"
                        else -> if (power.isPowerSaveMode) "low" else "normal"
                    }
                    worker.post { record("power_change", 0, state) }
                }
            }
            context.applicationContext.registerReceiver(receiver, android.content.IntentFilter().apply {
                addAction(android.content.Intent.ACTION_SCREEN_OFF)
                addAction(android.content.Intent.ACTION_SCREEN_ON)
                addAction(android.os.PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            })
            if (android.os.Build.VERSION.SDK_INT >= 29) {
                power.addThermalStatusListener { level ->
                    worker.post { record("power_change", 0, "thermal", level) }
                }
            }
        }
        worker.post {
            directory.mkdirs()
            if (OpenRemoteViewerCore.loaded) {
                runCatching { OpenRemoteViewerCore.nativeLogStart(directory.path) }
            }
            tick()
        }
    }

    fun network(wifi: Boolean) {
        worker.post { record("network_change", 0, if (wifi) "wifi" else "online") }
    }

    private fun tick() {
        worker.postDelayed(::tick, 500)
        if (active <= 0) return
        val now = SystemClock.uptimeMillis()
        if (sent < 0) {
            sent = now
            warned = false
            sampled = false
            main.post {
                worker.post {
                    if (sent == now) {
                        val delay = SystemClock.uptimeMillis() - sent
                        if (delay >= 1000) {
                            if (!warned) record("main_thread_stall", delay)
                            record("main_thread_recovered", delay)
                        }
                        sent = -1
                    }
                }
            }
            return
        }
        if (!warned && now - sent >= 1000) {
            warned = true
            record("main_thread_stall", now - sent)
        }
        if (!sampled && now - sent >= 3000) {
            sampled = true
            runCatching {
                val frames = main.looper.thread.stackTrace.take(64)
                File(directory, "hang-${Process.myPid()}-${System.currentTimeMillis()}.log")
                    .writeText(frames.joinToString("\n") {
                        "native+0x${it.lineNumber.coerceAtLeast(0).toString(16)}\n${it.className}.${it.methodName}"
                    })
            }
        }
    }

    private fun record(event: String, delay: Long, state: String? = null, thermal: Int? = null) {
        val kv = if (state == null) """{"blockedMs":$delay}""" else
            org.json.JSONObject().put("state", state).put("level", thermal).toString()
        runCatching {
            val ts = utc.format(Date())
            val day = ts.take(10).replace("-", "")
            val pid = Process.myPid()
            val base = "native-$pid-$day"
            val file = File(directory, "$base.jsonl")
            if (file.length() > 2097152 - 512 && !file.renameTo(File(directory, "$base.1.jsonl"))) return
            val level = if (event.endsWith("stall")) "WARN" else "INFO"
            val ms = SystemClock.uptimeMillis() - origin
            file.appendText("""{"ts":"$ts","monoMs":$ms,"pid":$pid,"sid":"-","proc":"native-android","mod":"watchdog","lvl":"$level","ev":"$event","kv":$kv}""" + "\n")
        }
    }

    override fun onActivityResumed(activity: Activity) { worker.post { active++ } }
    override fun onActivityPaused(activity: Activity) { worker.post { active--; sent = -1 } }
    override fun onActivityCreated(activity: Activity, state: Bundle?) {}
    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivityDestroyed(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
}
