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

#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace openremote_native::media_internal {

namespace h264_color {

// The tested drivers set video_signal_type_present and colour_description_present,
// but may write the wrong values. Walk the SPS to the existing fields so that
// cropping, timing, HRD and all other flags stay exactly where the driver put them.
struct SpsReader {
  const std::vector<uint8_t>& data;
  size_t pos = 0;
  bool valid = true;

  uint32_t Read(unsigned bits) {
    if (pos + bits > data.size() * 8) {
      valid = false;
      return 0;
    }
    uint32_t value = 0;
    for (unsigned i = 0; i < bits; ++i, ++pos) {
      value = (value << 1) | ((data[pos / 8] >> (7 - pos % 8)) & 1);
    }
    return value;
  }

  uint32_t Ue() {
    unsigned zeros = 0;
    while (valid && Read(1) == 0) {
      if (++zeros > 30) {
        valid = false;
        return 0;
      }
    }
    return (uint32_t{1} << zeros) - 1 + Read(zeros);
  }

  void ScalingList(unsigned entries) {
    unsigned next = 8;
    for (unsigned i = 0; i < entries && next && valid; ++i) {
      const unsigned delta = Ue();
      next = (next + (delta & 1 ? (delta + 1) / 2 : 256 - delta / 2)) & 255;
    }
  }
};

inline bool HasChromaFields(unsigned profile) {
  switch (profile) {
    case 44: case 83: case 86: case 100: case 110: case 118: case 122: case 128:
    case 134: case 135: case 138: case 139: case 144: case 244:
      return true;
    default:
      return false;
  }
}

inline std::optional<size_t> FindColorFields(const std::vector<uint8_t>& rbsp) {
  SpsReader bits{rbsp};
  const auto profile = bits.Read(8);
  bits.Read(16);  // constraint flags and level
  bits.Ue();  // SPS id
  if (HasChromaFields(profile)) {
    const auto chroma = bits.Ue();
    if (chroma > 3) return std::nullopt;
    if (chroma == 3) bits.Read(1);
    bits.Ue();
    bits.Ue();
    bits.Read(1);
    if (bits.Read(1)) {
      for (unsigned i = 0; i < (chroma == 3 ? 12u : 8u); ++i) {
        if (bits.Read(1)) bits.ScalingList(i < 6 ? 16 : 64);
      }
    }
  }
  bits.Ue();  // log2_max_frame_num_minus4
  const auto poc = bits.Ue();
  if (poc == 0) {
    bits.Ue();
  } else if (poc == 1) {
    bits.Read(1);
    bits.Ue();  // signed Exp-Golomb has the same codeword length
    bits.Ue();
    const auto cycle = bits.Ue();
    if (cycle > 255) return std::nullopt;
    for (unsigned i = 0; i < cycle; ++i) bits.Ue();
  } else if (poc != 2) {
    return std::nullopt;
  }
  bits.Ue();  // max_num_ref_frames
  bits.Read(1);
  bits.Ue();  // width
  bits.Ue();  // height
  if (!bits.Read(1)) bits.Read(1);
  bits.Read(1);
  if (bits.Read(1)) for (int i = 0; i < 4; ++i) bits.Ue();
  if (!bits.Read(1)) return std::nullopt;  // VUI present
  if (bits.Read(1) && bits.Read(8) == 255) bits.Read(32);
  if (bits.Read(1)) bits.Read(1);  // overscan
  if (!bits.Read(1)) return std::nullopt;  // video signal type present
  bits.Read(3);  // video format
  const size_t at = bits.pos;
  bits.Read(1);  // full range
  if (!bits.Read(1)) return std::nullopt;  // colour description present
  bits.Read(24);
  return bits.valid ? std::optional<size_t>(at) : std::nullopt;
}

inline size_t NextNal(const uint8_t* data, size_t size, size_t start) {
  for (size_t i = start; i + 2 < size; ++i) {
    if (!data[i] && !data[i + 1] && data[i + 2] == 1) return i;
  }
  return size;
}

}  // namespace h264_color

// Only replace present fields. The caller's encoder configuration is still
// responsible for requesting VUI. Return an empty buffer for an untouched AU.
inline void TagH264Bt709(const uint8_t* data, size_t size, std::vector<uint8_t>& output) {
  using namespace h264_color;
  output.clear();
  size_t copied = 0;
  for (size_t start = NextNal(data, size, 0); start + 3 < size;) {
    const size_t nal = start + 3;
    const size_t next = NextNal(data, size, nal + 1);
    if ((data[nal] & 31) == 7 && next - nal <= 4096) {
      size_t end = next;
      while (end > nal + 1 && data[end - 1] == 0) --end;
      std::vector<uint8_t> rbsp;
      rbsp.reserve(end - nal);
      unsigned zeros = 0;
      for (size_t i = nal + 1; i < end; ++i) {
        const uint8_t byte = data[i];
        if (zeros >= 2 && byte == 3) {
          zeros = 0;
          continue;
        }
        rbsp.push_back(byte);
        zeros = byte == 0 ? zeros + 1 : 0;
      }
      if (const auto color = FindColorFields(rbsp)) {
        // full_range=0, colour_description_present=1, primaries=1,
        // transfer=1, matrix=1. All lengths and remaining SPS bits stay intact.
        constexpr uint32_t limited_709 = (uint32_t{1} << 24) | 0x010101;
        bool changed = false;
        for (unsigned bit = 0; bit < 26; ++bit) {
          const size_t pos = *color + bit;
          const uint8_t mask = uint8_t{1} << (7 - pos % 8);
          const bool wanted = (limited_709 >> (25 - bit)) & 1;
          if (bool(rbsp[pos / 8] & mask) != wanted) {
            rbsp[pos / 8] ^= mask;
            changed = true;
          }
        }
        if (changed) {
          output.insert(output.end(), data + copied, data + nal + 1);
          zeros = 0;
          for (uint8_t byte : rbsp) {
            if (zeros >= 2 && byte <= 3) {
              output.push_back(3);
              zeros = 0;
            }
            output.push_back(byte);
            zeros = byte == 0 ? zeros + 1 : 0;
          }
          copied = end;
        }
      }
    }
    start = next;
  }
  if (copied) output.insert(output.end(), data + copied, data + size);
}

}  // namespace openremote_native::media_internal
