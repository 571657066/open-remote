// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package org.openremote.native_plugin

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

/**
 * Plays 48 kHz stereo Opus packets using Android's built-in `audio/opus`
 * [MediaCodec] decoder (Android 10 / API 29+) and low-latency [AudioTrack].
 */
internal class RemoteAudioPlayer {
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "openremote-audio-playback").apply { isDaemon = true }
    }
    private var codec: MediaCodec? = null
    private var track: AudioTrack? = null
    private var active = false
    private var muted = false
    private var ptsUs = 0L

    fun setMuted(value: Boolean) {
        if (executor.isShutdown) return
        try {
            executor.execute {
                muted = value
                track?.setVolume(if (value) 0f else 1f)
            }
        } catch (_: Throwable) {
        }
    }

    fun start() {
        if (executor.isShutdown) return
        try {
            executor.execute {
            if (active || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return@execute
            try {
                val sampleRate = 48_000
                val channels = 2
                val minBuf = AudioTrack.getMinBufferSize(
                    sampleRate,
                    AudioFormat.CHANNEL_OUT_STEREO,
                    AudioFormat.ENCODING_PCM_16BIT,
                )
                val audioTrack = AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(sampleRate)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .build()
                    )
                    .setBufferSizeInBytes(maxOf(minBuf * 2, 7680))
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                    .build()

                val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, sampleRate, channels)
                // Standard RFC 7845 OpusHead (48 kHz stereo, 0 pre-skip).
                val opusHead = byteArrayOf(
                    'O'.code.toByte(), 'p'.code.toByte(), 'u'.code.toByte(), 's'.code.toByte(),
                    'H'.code.toByte(), 'e'.code.toByte(), 'a'.code.toByte(), 'd'.code.toByte(),
                    1, 2, 0, 0,
                    0x80.toByte(), 0xbb.toByte(), 0, 0,
                    0, 0, 0,
                )
                val preSkipNs = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(0L).array()
                val seekPreRollNs = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(80_000_000L).array()
                format.setByteBuffer("csd-0", ByteBuffer.wrap(opusHead))
                format.setByteBuffer("csd-1", ByteBuffer.wrap(preSkipNs))
                format.setByteBuffer("csd-2", ByteBuffer.wrap(seekPreRollNs))

                val decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
                decoder.configure(format, null, null, 0)
                decoder.start()

                audioTrack.setVolume(if (muted) 0f else 1f)
                audioTrack.play()
                codec = decoder
                track = audioTrack
                active = true
            } catch (_: Throwable) {
                stopLocked()
            }
        }
        } catch (_: Throwable) {
        }
    }

    fun decode(packet: ByteArray) {
        if (packet.isEmpty() || packet.size > 2048 || executor.isShutdown) return
        try {
            executor.execute {
            val decoder = codec ?: return@execute
            val audioTrack = track ?: return@execute
            if (!active || muted) return@execute
            try {
                val inIndex = decoder.dequeueInputBuffer(5_000)
                if (inIndex >= 0) {
                    val inBuf = decoder.getInputBuffer(inIndex) ?: return@execute
                    inBuf.clear()
                    inBuf.put(packet)
                    ptsUs += 20_000L
                    decoder.queueInputBuffer(inIndex, 0, packet.size, ptsUs, 0)
                }
                val info = MediaCodec.BufferInfo()
                while (true) {
                    val outIndex = decoder.dequeueOutputBuffer(info, 0)
                    if (outIndex >= 0) {
                        val outBuf = decoder.getOutputBuffer(outIndex)
                        if (outBuf != null && info.size > 0) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            audioTrack.write(outBuf, info.size, AudioTrack.WRITE_NON_BLOCKING)
                        }
                        decoder.releaseOutputBuffer(outIndex, false)
                    } else {
                        break
                    }
                }
            } catch (_: Throwable) {
                // Ignore transient packet errors.
            }
        }
        } catch (_: Throwable) {
        }
    }

    fun stop() {
        if (!executor.isShutdown) {
            try {
                executor.execute { stopLocked() }
            } catch (_: Throwable) {
            }
            executor.shutdown()
        }
    }

    private fun stopLocked() {
        active = false
        try { codec?.stop() } catch (_: Throwable) {}
        try { codec?.release() } catch (_: Throwable) {}
        codec = null
        try { track?.stop() } catch (_: Throwable) {}
        try { track?.release() } catch (_: Throwable) {}
        track = null
    }
}
