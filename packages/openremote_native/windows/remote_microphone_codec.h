// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
