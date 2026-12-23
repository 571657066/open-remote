// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#ifndef OPENREMOTE_NATIVE_AMD_HEVC_OUTPUT_H_
#define OPENREMOTE_NATIVE_AMD_HEVC_OUTPUT_H_

#include <algorithm>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace openremote_native::media_internal {

struct HevcOutput {
  std::size_t filler_bytes = 0;
  bool tiny_inter = false;
  bool idr = false;
};

// Inspect a normalized Annex B access unit. Copy only if filtering was
// requested and the access unit contains a filler NAL. On malformed input the
// caller keeps the original bytes and discards the inspection results.
inline bool InspectHevcOutput(const uint8_t* data, std::size_t size, HevcOutput& output,
                             std::vector<uint8_t>* filtered = nullptr) {
  auto start_code_size = [data, size](std::size_t at) -> std::size_t {
    if (size - at < 3 || data[at] || data[at + 1]) return 0;
    if (data[at + 2] == 1) return 3;
    return size - at >= 4 && !data[at + 2] && data[at + 3] == 1 ? 4 : 0;
  };
  if (filtered) filtered->clear();
  HevcOutput info;
  unsigned vcl_count = 0;
  std::size_t keep_from = 0;
  std::size_t start = 0;
  std::size_t prefix = start_code_size(start);
  if (!prefix) return false;
  while (prefix) {
    const std::size_t nal = start + prefix;
    std::size_t next = nal;
    std::size_t next_prefix = 0;
    while (next < size && !(next_prefix = start_code_size(next))) ++next;
    if (next - nal < 2 || (data[nal] & 0x80) || !(data[nal + 1] & 7)) return false;

    const unsigned type = (data[nal] >> 1) & 63;
    if (type == 38) {  // FD_NUT
      // Filler RBSP is ff_byte(s) followed by rbsp_trailing_bits. Check it
      // before dropping bytes: a length prefix can resemble a start code.
      const std::size_t payload = nal + 2;
      std::size_t end = next;
      while (end > payload && data[end - 1] == 0) --end;
      if (end == payload || data[end - 1] != 0x80 ||
          !std::all_of(data + payload, data + end - 1, [](uint8_t byte) { return byte == 0xff; })) {
        return false;
      }
      info.filler_bytes += next - start;
      if (filtered) filtered->insert(filtered->end(), data + keep_from, data + start);
      keep_from = next;
    } else if (type < 32) {
      ++vcl_count;
      // A single unusually small TRAIL slice is a proxy for the AMD P-skip
      // symptom. A small VCL NAL does not prove that the picture is unchanged.
      info.tiny_inter = vcl_count == 1 && type <= 1 && next - nal <= 64;
      info.idr = info.idr || type == 19 || type == 20;
    }
    start = next;
    prefix = next_prefix;
  }
  if (filtered && info.filler_bytes) filtered->insert(filtered->end(), data + keep_from, data + size);
  output = info;
  return true;
}

class HevcSkipRecovery {
 public:
  using Clock = std::chrono::steady_clock;

  bool Observe(bool suspect, Clock::time_point now) {
    using namespace std::chrono_literals;
    if (!suspect) {
      last_suspect_.reset();
      return false;
    }
    if (!last_suspect_ || now - *last_suspect_ > 250ms) first_suspect_ = now;
    last_suspect_ = now;
    if (now - first_suspect_ < 1s || now < next_request_) return false;
    next_request_ = now + 5s;
    return true;
  }

 private:
  std::optional<Clock::time_point> last_suspect_;
  Clock::time_point first_suspect_{}, next_request_{};
};

}  // namespace openremote_native::media_internal

#endif  // OPENREMOTE_NATIVE_AMD_HEVC_OUTPUT_H_
