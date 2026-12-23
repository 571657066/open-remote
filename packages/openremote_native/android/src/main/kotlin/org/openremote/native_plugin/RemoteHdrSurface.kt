// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package org.openremote.native_plugin

import android.annotation.TargetApi
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class RemoteHdrViewFactory(private val lookup: (String) -> RemoteViewerSession?) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, arguments: Any?): PlatformView {
        val session = (arguments as? String)?.let(lookup)
        return if (Build.VERSION.SDK_INT >= 34 && session != null) {
            RemoteHdrSurface(context, session)
        } else {
            object : PlatformView {
                private val view = View(context)
                override fun getView(): View = view
                override fun dispose() {}
            }
        }
    }
}

/** MediaCodec renders PQ directly to the SurfaceView through SurfaceFlinger. */
@TargetApi(34)
internal class RemoteHdrSurface(context: Context, private val session: RemoteViewerSession) :
    SurfaceHolder.Callback, PlatformView, DisplayManager.DisplayListener {

    private val view = SurfaceView(context).apply {
        isClickable = false
        isFocusable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    }
    private val displays = context.getSystemService(DisplayManager::class.java)

    init {
        view.holder.addCallback(this)
        displays?.registerDisplayListener(this, Handler(Looper.getMainLooper()))
    }

    val headroom: Float get() = view.display?.hdrSdrRatio ?: 1f

    override fun getView(): View = view

    override fun surfaceCreated(holder: SurfaceHolder) {
        if (supportsDisplay(view.display)) session.attachHdr(this, holder.surface)
        else session.hdrUnavailable(this)
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    override fun surfaceDestroyed(holder: SurfaceHolder) = session.detachHdr(this)

    override fun onDisplayAdded(displayId: Int) {}

    override fun onDisplayRemoved(displayId: Int) {
        if (!supportsDisplay(view.display)) session.hdrUnavailable(this)
    }

    override fun onDisplayChanged(displayId: Int) {
        if (!supportsDisplay(view.display)) session.hdrUnavailable(this)
    }

    override fun dispose() {
        view.holder.removeCallback(this)
        displays?.unregisterDisplayListener(this)
        session.detachHdr(this)
    }

    companion object {
        private fun supportsDisplay(display: Display?): Boolean =
            display?.hdrCapabilities?.supportedHdrTypes?.contains(Display.HdrCapabilities.HDR_TYPE_HDR10) == true

        fun available(context: Context): Boolean =
            Build.VERSION.SDK_INT >= 34 &&
                context.getSystemService(DisplayManager::class.java)?.displays?.any(::supportsDisplay) == true
    }
}
