// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// Linux PulseAudio/PipeWire system audio capture -> Opus (BSD-3-Clause libopus via dlopen).
#pragma once

#include <cstdint>
#include <functional>

namespace openremote_linux {

class LinuxAudioCapture {
 public:
  using Callback = std::function<void(const uint8_t* opus_packet, size_t size)>;

  LinuxAudioCapture();
  ~LinuxAudioCapture();

  LinuxAudioCapture(const LinuxAudioCapture&) = delete;
  LinuxAudioCapture& operator=(const LinuxAudioCapture&) = delete;

  bool Start(Callback on_packet);
  void Stop();

  static bool Available();

 private:
  struct Impl;
  Impl* impl_ = nullptr;
};

}  // namespace openremote_linux
