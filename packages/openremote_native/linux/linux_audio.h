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
