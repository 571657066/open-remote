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

#ifndef OPENREMOTE_NATIVE_FRAME_TIMING_H_
#define OPENREMOTE_NATIVE_FRAME_TIMING_H_

#include <cstdint>
#include <cstdio>
#include <chrono>
#include <cstring>
#include <optional>
#include <vector>

namespace openremote_native {
struct FrameLatencyAnchor {
  std::chrono::steady_clock::time_point at;
  int64_t age_us = 0;
  uint32_t error_us = 0;
  char source = 0;
  std::optional<double> Milliseconds(std::chrono::steady_clock::time_point now) const {
    if (now < at) return std::nullopt;
    const double ms = static_cast<double>(age_us) / 1000.0 + std::chrono::duration<double, std::milli>(now - at).count();
    return ms < 10000 ? std::optional<double>(ms) : std::nullopt;
  }
};

inline bool FrameTimingHex(const uint8_t* p, size_t length, uint64_t* value) {
  uint64_t result = 0;
  for (size_t i = 0; i < length; ++i) {
    const auto c = p[i];
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    result = (result << 4) | (c <= '9' ? c - '0' : c - 'a' + 10);
  }
  *value = result;
  return true;
}

inline std::optional<FrameLatencyAnchor> ReadMappedFrameTiming(const uint8_t* frame, size_t size) {
  const auto before = std::chrono::steady_clock::now();
  const auto wall_us = std::chrono::duration_cast<std::chrono::microseconds>(
      std::chrono::system_clock::now().time_since_epoch()).count();
  const auto after = std::chrono::steady_clock::now();
  if (after - before > std::chrono::milliseconds(1)) return std::nullopt;
  constexpr char uuid[] = "OpenRemoteTimeV1";
  const size_t limit = size < 4096 ? size : 4096;
  for (size_t i = 7; i + 16 + 27 <= limit; ++i) {
    if (frame[i] != 'O' || std::memcmp(frame + i, uuid, 16) != 0) continue;
    const uint8_t h264[] = {0, 0, 0, 1, 6, 5, 42};
    const uint8_t h265[] = {0, 0, 0, 1, 0x4e, 1, 5, 42};
    if (std::memcmp(frame + i - 7, h264, sizeof(h264)) != 0 &&
        (i < 8 || std::memcmp(frame + i - 8, h265, sizeof(h265)) != 0)) continue;
    const uint8_t* body = frame + i + 16;
    uint64_t time = 0, error = 0;
    if (body[0] != 'L' || (body[1] != 's' && body[1] != 'd' && body[1] != 'c') || body[26] != 0x80 ||
        !FrameTimingHex(body + 2, 16, &time) || !FrameTimingHex(body + 18, 8, &error) ||
        time == 0 || time > static_cast<uint64_t>(wall_us) || wall_us - static_cast<int64_t>(time) > 10000000 ||
        error > 4294966295ULL) continue;
    return FrameLatencyAnchor{before, wall_us - static_cast<int64_t>(time), static_cast<uint32_t>(error + 1000),
                              static_cast<char>(body[1])};
  }
  return std::nullopt;
}

// Skippable user-data SEI. ASCII hex prevents accidental Annex B start codes.
inline std::vector<uint8_t> MarkFrameTiming(const uint8_t* frame, size_t size, bool hevc, int64_t source_us) {
  std::vector<uint8_t> out{0, 0, 0, 1};
  if (hevc) out.insert(out.end(), {0x4e, 1, 5, 42});
  else out.insert(out.end(), {6, 5, 42});
  const char uuid[] = "OpenRemoteTimeV1";
  out.insert(out.end(), uuid, uuid + 16);
  char body[27]{};
  std::snprintf(body, sizeof(body), "Hd%016llx%08x", static_cast<unsigned long long>(source_us), 0u);
  out.insert(out.end(), body, body + 26);
  out.push_back(0x80);
  out.insert(out.end(), frame, frame + size);
  return out;
}
}  // namespace openremote_native
#endif
