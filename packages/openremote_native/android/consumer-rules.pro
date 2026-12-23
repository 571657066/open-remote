# SPDX-License-Identifier: GPL-3.0-only
# OpenRemote original portions only. Copyright (c) 2026 pepedd864.
# See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
# Third-party materials retain their own licenses. See THIRD_PARTY.md.

-keep class org.openremote.native_plugin.OpenRemoteViewerCore { *; }
-keep interface org.openremote.native_plugin.OpenRemoteViewerCore$FrameListener { *; }
-keep class * implements org.openremote.native_plugin.OpenRemoteViewerCore$FrameListener {
    public void onFrame(int, byte[]);
}
