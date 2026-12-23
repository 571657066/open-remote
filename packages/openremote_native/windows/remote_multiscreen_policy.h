// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#ifndef OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_POLICY_H_
#define OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_POLICY_H_

#include <atomic>
#include <cstddef>

namespace openremote_native {

constexpr bool CanReserveMultiScreen(std::size_t outputs, bool can_add_virtual) {
  return outputs >= 2 ? outputs <= 4 : can_add_virtual;
}

constexpr bool CanCaptureMultiScreen(bool has_helper, bool helper_multi_screen, bool helper_display_target) {
  return !has_helper || (helper_multi_screen && helper_display_target);
}

// The lane submits the latest rate. The capture thread acknowledges it when
// the encoder has processed the change.
class MultiScreenRateUpdate {
 public:
  explicit MultiScreenRateUpdate(int initial) : submitted_(initial) {}

  bool TrySubmit(int rate) {
    if (rate == submitted_ || pending_.exchange(true)) return false;
    submitted_ = rate;
    return true;
  }

  void Complete() { pending_ = false; }

 private:
  int submitted_;
  std::atomic<bool> pending_{false};
};

}  // namespace openremote_native

#endif
