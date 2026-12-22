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
