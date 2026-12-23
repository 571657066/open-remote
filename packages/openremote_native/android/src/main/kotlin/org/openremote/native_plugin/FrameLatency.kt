// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package org.openremote.native_plugin

internal data class FrameLatencyReading(
    val ms: Double,
    val errorUs: Long,
    val source: String,
    val callbackEstimate: Boolean,
)

/** Mapped source time for one access unit, anchored to this device's monotonic clock. */
internal data class FrameLatencyAnchor(
    val atNs: Long,
    val ageUs: Long,
    val errorUs: Long,
    val source: String,
) {
    fun reading(renderedNs: Long, callbackNs: Long, presentationUs: Long): FrameLatencyReading? {
        if (callbackNs < atNs) return null
        // Some surface consumers report the buffer's media PTS as nanoTime.
        // It is not a system-clock render instant, even if it happens to fall
        // inside the plausible interval. The callback itself is a later,
        // observable boundary; its scheduling delay is unknown and is shown.
        val mediaTimestamp = presentationUs >= 0 && presentationUs <= Long.MAX_VALUE / 1000 &&
            renderedNs == presentationUs * 1000
        val callbackEstimate = mediaTimestamp || renderedNs < atNs || renderedNs > callbackNs
        val end = if (callbackEstimate) callbackNs else renderedNs
        val ms = ageUs / 1000.0 + (end - atNs) / 1_000_000.0
        return if (ms >= 0 && ms < 10_000.0) FrameLatencyReading(ms, errorUs, source, callbackEstimate) else null
    }

    companion object {
        private val uuid = "OpenRemoteTimeV1".toByteArray(Charsets.US_ASCII)

        fun read(frame: ByteArray, wallUs: Long, nowNs: Long): FrameLatencyAnchor? {
            // The host puts the SEI before the access unit. Avoid scanning or
            // copying the compressed picture when it has no timing sample.
            val limit = minOf(frame.size - (uuid.size + 27), 4096)
            for (i in 7..limit) {
                if (uuid.indices.any { frame[i + it] != uuid[it] }) continue
                val h264 = i >= 7 && frame.copyOfRange(i - 7, i).contentEquals(byteArrayOf(0, 0, 0, 1, 6, 5, 42))
                val h265 = i >= 8 && frame.copyOfRange(i - 8, i).contentEquals(byteArrayOf(0, 0, 0, 1, 0x4e, 1, 5, 42))
                if (!h264 && !h265) continue
                val p = i + uuid.size
                if (frame[p] != 'L'.code.toByte() || frame[p + 26] != 0x80.toByte()) continue
                val source = frame[p + 1].toInt().toChar().toString()
                if (source != "s" && source != "d" && source != "c") continue
                val stamp = String(frame, p + 2, 16, Charsets.US_ASCII).toLongOrNull(16) ?: continue
                val error = String(frame, p + 18, 8, Charsets.US_ASCII).toLongOrNull(16) ?: continue
                val age = wallUs - stamp
                if (stamp <= 0 || age !in 0..10_000_000) continue
                // currentTimeMillis has at most millisecond resolution.
                return FrameLatencyAnchor(nowNs, age, error + 1000, source)
            }
            return null
        }
    }
}
