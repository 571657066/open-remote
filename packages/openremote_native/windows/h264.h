// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#pragma once

#include <cstddef>
#include <cstdint>

namespace openremote_native::media_internal {

inline int H264Level(int width, int height, int fps, int bitrate) {
  // H.264 Annex A, allowing for the padded macroblock rows at 1080p.
  const int64_t blocks = ((width + 15) / 16) * int64_t((height + 15) / 16);
  if (blocks <= 8704 && blocks * fps <= 522240 && bitrate <= 62500000) return 42;
  if (blocks <= 36864 && blocks * fps <= 2073600 && bitrate <= 300000000) return 52;
  return 62;
}

inline unsigned H264NalFlags(const uint8_t* data, size_t size) {
  unsigned flags = 0;
  for (size_t i = 0; i + 3 < size; ++i) {
    if (data[i] || data[i + 1] || data[i + 2] != 1) continue;
    switch (data[i + 3] & 31) {
      case 5: flags |= 1; break;
      case 7: flags |= 2; break;
      case 8: flags |= 4; break;
    }
  }
  return flags;
}

}  // namespace openremote_native::media_internal
