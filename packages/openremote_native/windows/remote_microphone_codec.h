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

// Pure C++ microphone framing, base64 encoding, and privacy helpers shared by
// Windows microphone capture and host unit tests.
#ifndef OPENREMOTE_NATIVE_REMOTE_MICROPHONE_CODEC_H_
#define OPENREMOTE_NATIVE_REMOTE_MICROPHONE_CODEC_H_

#include <algorithm>
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

namespace openremote_native {

constexpr int kMicrophoneSampleRate = 48000;
constexpr int kMicrophoneChannels = 2;
constexpr int kMicrophoneFrameSamples = 960;  // 20 ms at 48 kHz.
constexpr int kMicrophoneBitrate = 48000;
constexpr size_t kMicrophoneMaxOpusBytes = 1275;  // hostio.MicrophoneMaxOpus
constexpr int kMicrophoneMaxInflight = 6;
constexpr int kMicrophoneMaxAgeMs = 100;

inline std::string Base64Encode(const uint8_t* data, size_t size) {
  static constexpr char kAlphabet[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  if (!data || size == 0) return {};
  std::string out;
  out.reserve(((size + 2) / 3) * 4);
  size_t i = 0;
  while (i + 3 <= size) {
    const uint32_t triple = (static_cast<uint32_t>(data[i]) << 16) |
                            (static_cast<uint32_t>(data[i + 1]) << 8) |
                            static_cast<uint32_t>(data[i + 2]);
    out.push_back(kAlphabet[(triple >> 18) & 0x3F]);
    out.push_back(kAlphabet[(triple >> 12) & 0x3F]);
    out.push_back(kAlphabet[(triple >> 6) & 0x3F]);
    out.push_back(kAlphabet[triple & 0x3F]);
    i += 3;
  }
  const size_t rem = size - i;
  if (rem == 1) {
    const uint32_t v = static_cast<uint32_t>(data[i]) << 16;
    out.push_back(kAlphabet[(v >> 18) & 0x3F]);
    out.push_back(kAlphabet[(v >> 12) & 0x3F]);
    out.push_back('=');
    out.push_back('=');
  } else if (rem == 2) {
    const uint32_t v =
        (static_cast<uint32_t>(data[i]) << 16) | (static_cast<uint32_t>(data[i + 1]) << 8);
    out.push_back(kAlphabet[(v >> 18) & 0x3F]);
    out.push_back(kAlphabet[(v >> 12) & 0x3F]);
    out.push_back(kAlphabet[(v >> 6) & 0x3F]);
    out.push_back('=');
  }
  return out;
}

inline bool IsConsentValueDenied(std::wstring_view value) {
  if (value.size() != 4) return false;
  return (value[0] == L'D' || value[0] == L'd') &&
         (value[1] == L'E' || value[1] == L'e') &&
         (value[2] == L'N' || value[2] == L'n') &&
         (value[3] == L'Y' || value[3] == L'y');
}

// Accumulates 48 kHz interleaved stereo float samples and emits exact 20 ms
// (960-frame) blocks. Caps backlog to avoid bursting above the host packet rate
// limit or building stale latency.
class MicrophoneFrameAccumulator {
 public:
  static constexpr size_t kFrameFloats = kMicrophoneFrameSamples * kMicrophoneChannels;
  static constexpr size_t kMaxBufferedFrames = 4;  // 80 ms cap.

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

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_MICROPHONE_CODEC_H_
