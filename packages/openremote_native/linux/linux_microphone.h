// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
