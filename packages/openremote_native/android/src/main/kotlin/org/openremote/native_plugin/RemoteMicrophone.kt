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

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import java.util.concurrent.atomic.AtomicBoolean

/** Captures mono 48 kHz PCM and encodes one Opus access unit per callback. */
internal class RemoteMicrophone {
    private val running = AtomicBoolean(false)
    @Volatile private var recorder: AudioRecord? = null

    @SuppressLint("MissingPermission") // MainActivity grants RECORD_AUDIO before the session starts capture.
    fun start(onReady: () -> Unit, packet: (ByteArray) -> Unit, failed: () -> Unit) {
        if (!running.compareAndSet(false, true)) return
        Thread({
            var audio: AudioRecord? = null
            var codec: MediaCodec? = null
            try {
                val min = AudioRecord.getMinBufferSize(48_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                check(min > 0)
                val capture = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, 48_000,
                    AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min, 3840))
                audio = capture
                recorder = capture
                check(capture.state == AudioRecord.STATE_INITIALIZED)
                val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
                codec = encoder
                val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48_000, 1)
                format.setInteger(MediaFormat.KEY_BIT_RATE, 40_000)
                format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 1920)
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                encoder.start()
                if (!running.get()) return@Thread
                capture.startRecording()
                onReady()
                val pcm = ByteArray(1920)
                val info = MediaCodec.BufferInfo()
                var ptsUs = 0L
                while (running.get()) {
                    var size = 0
                    while (running.get() && size < pcm.size) {
                        val count = capture.read(pcm, size, pcm.size - size, AudioRecord.READ_BLOCKING)
                        check(count > 0)
                        size += count
                    }
                    if (!running.get()) break
                    val input = encoder.dequeueInputBuffer(10_000)
                    if (input >= 0) {
                        val buffer = checkNotNull(encoder.getInputBuffer(input))
                        buffer.clear()
                        buffer.put(pcm, 0, size)
                        encoder.queueInputBuffer(input, 0, size, ptsUs, 0)
                    }
                    ptsUs += 20_000
                    var output = encoder.dequeueOutputBuffer(info, 0)
                    while (output >= 0) {
                        val buffer = encoder.getOutputBuffer(output)
                        if (buffer != null && info.size in 1..1275 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            packet(ByteArray(info.size).also { buffer.get(it) })
                        }
                        encoder.releaseOutputBuffer(output, false)
                        output = encoder.dequeueOutputBuffer(info, 0)
                    }
                }
            } catch (_: Exception) {
                if (running.get()) failed()
            } finally {
                running.set(false)
                recorder = null
                audio?.let { runCatching { it.stop() }; it.release() }
                codec?.let { runCatching { it.stop() }; it.release() }
            }
        }, "openremote-microphone").start()
    }

    fun stop() {
        running.set(false)
        recorder?.let { runCatching { it.stop() } }
    }
}
