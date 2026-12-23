// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#ifndef OPENREMOTE_NATIVE_CAPTURE_TIMING_H_
#define OPENREMOTE_NATIVE_CAPTURE_TIMING_H_

#include <cstdint>
#include <optional>
#include <limits>

namespace openremote_native {

// A single capture thread; all values use the same QPC tick frequency.
class CaptureTiming {
 public:
  // WinRT TimeSpan uses 100 ns units; its epoch is the QPC epoch.
  static std::optional<int64_t> QpcTo100ns(int64_t ticks, int64_t frequency) {
    if (ticks <= 0 || frequency <= 0) return std::nullopt;
    const double units = static_cast<double>(ticks) * 10000000.0 / static_cast<double>(frequency);
    if (units >= static_cast<double>((std::numeric_limits<int64_t>::max)())) return std::nullopt;
    return static_cast<int64_t>(units);
  }
  static std::optional<double> Milliseconds(int64_t present, int64_t received, int64_t frequency) {
    if (present <= 0 || received < present || frequency <= 0) return std::nullopt;
    const double ms = static_cast<double>(received - present) * 1000.0 / static_cast<double>(frequency);
    return ms < 2000.0 ? std::optional<double>(ms) : std::nullopt;
  }

  void Add(int64_t present, int64_t received, int64_t frequency) {
    if (present <= last_present_) return;
    const auto ms = Milliseconds(present, received, frequency);
    if (!ms) return;
    last_present_ = present;
    last_received_ = received;
    total_ += *ms;
    ++count_;
  }

  std::optional<double> TakeAverage(int64_t now, int64_t frequency) {
    std::optional<double> average;
    if (count_ && Milliseconds(last_received_, now, frequency)) average = total_ / count_;
    total_ = 0;
    count_ = 0;
    return average;
  }

  void Reset() { *this = CaptureTiming{}; }

 private:
  double total_ = 0;
  int count_ = 0;
  int64_t last_present_ = 0;
  int64_t last_received_ = 0;
};

}  // namespace openremote_native
#endif
