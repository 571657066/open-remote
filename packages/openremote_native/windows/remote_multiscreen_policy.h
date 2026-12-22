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
