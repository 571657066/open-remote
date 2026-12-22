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

// Linux PulseAudio/PipeWire controller microphone enumeration and capture -> Opus
// (dynamically linked LGPL-2.1+ libpulse + BSD-3-Clause libopus).
#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct pa_mainloop;

namespace openremote_linux {

constexpr int kMicrophoneSampleRate = 48000;
constexpr int kMicrophoneChannels = 2;
constexpr int kMicrophoneFrameSamples = 960;  // 20 ms at 48 kHz
constexpr int kMicrophoneBitrate = 48000;
constexpr size_t kMicrophoneMaxOpusBytes = 1275;  // hostio.MicrophoneMaxOpus

struct MicrophoneInputDevice {
  std::string uid;
  std::string name;
};

// Enumerates active non-monitor PulseAudio/PipeWire capture sources, sorted by display name.
std::vector<MicrophoneInputDevice> ListLinuxMicrophoneInputs();

// Captures a local PulseAudio/PipeWire microphone (system default when [input_uid] is empty)
// and emits 20 ms 48 kHz stereo Opus packets (48 kbps) matching macOS/Windows format.
class LinuxMicrophoneCapture {
 public:
  enum class Error { kNone, kPermissionDenied, kInputUnavailable, kCaptureFailed };
  using OnPacket = std::function<void(const uint8_t* data, size_t size)>;
  using OnStarted = std::function<void(Error error)>;
  using OnError = std::function<void(Error error)>;

  static const char* ErrorCode(Error error);

  LinuxMicrophoneCapture(std::string input_uid, OnPacket on_packet, OnStarted on_started, OnError on_error);
  ~LinuxMicrophoneCapture();

  LinuxMicrophoneCapture(const LinuxMicrophoneCapture&) = delete;
  LinuxMicrophoneCapture& operator=(const LinuxMicrophoneCapture&) = delete;

  void Stop();

 private:
  void Run();

  std::string input_uid_;
  OnPacket on_packet_;
  OnStarted on_started_;
  OnError on_error_;
  std::atomic<bool> stop_{false};
  std::mutex wake_mutex_;
  pa_mainloop* wake_ml_ = nullptr;
  std::thread thread_;
};

// Accumulates 48 kHz interleaved stereo float samples into exact 20 ms (960-frame) blocks.
class LinuxMicrophoneFrameAccumulator {
 public:
  static constexpr size_t kFrameFloats = kMicrophoneFrameSamples * kMicrophoneChannels;
  static constexpr size_t kMaxBufferedFrames = 4;  // 80 ms cap

  void Clear() { buffer_.clear(); }

  void PushStereo(const float* samples, size_t frames, bool muted,
                  const std::function<void(const float*)>& on_frame) {
    if (frames == 0) return;
    if (muted || !samples) {
      buffer_.insert(buffer_.end(), frames * kMicrophoneChannels, 0.0f);
    } else {
      buffer_.insert(buffer_.end(), samples, samples + frames * kMicrophoneChannels);
    }
    const size_t max_floats = kFrameFloats * kMaxBufferedFrames;
    if (buffer_.size() > max_floats) {
      const size_t drop = (buffer_.size() - max_floats) & ~size_t{1};
      buffer_.erase(buffer_.begin(), buffer_.begin() + drop);
    }
    size_t offset = 0;
    while (buffer_.size() - offset >= kFrameFloats) {
      on_frame(buffer_.data() + offset);
      offset += kFrameFloats;
    }
    if (offset > 0) {
      buffer_.erase(buffer_.begin(), buffer_.begin() + offset);
    }
  }

 private:
  std::vector<float> buffer_;
};

}  // namespace openremote_linux
