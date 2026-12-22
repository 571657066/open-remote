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

#ifndef OPENREMOTE_NATIVE_REMOTE_MICROPHONE_DEFAULTS_H_
#define OPENREMOTE_NATIVE_REMOTE_MICROPHONE_DEFAULTS_H_

#include <array>
#include <cstddef>
#include <functional>
#include <mutex>
#include <string>

namespace openremote_native {

// Shares the temporary capture defaults between concurrent microphone players.
class RemoteMicrophoneDefaults {
 public:
  static constexpr size_t kRoleCount = 3;
  using Defaults = std::array<std::wstring, kRoleCount>;
  using Read = std::function<Defaults()>;
  using Select = std::function<bool(size_t, const std::wstring&)>;

  bool Acquire(const std::wstring& cable, const Read& read, const Select& select) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (users_ != 0 && cable_ != cable) return false;
    if (users_++ != 0) return true;

    cable_ = cable;
    // Snapshot all roles before any write, since Windows can group some defaults.
    previous_ = read();
    std::array<bool, kRoleCount> selected{};
    for (size_t role = 0; role < previous_.size(); ++role) {
      if (!previous_[role].empty() && previous_[role] != cable_) {
        selected[role] = select(role, cable_);
      }
    }
    const auto current = read();
    for (size_t role = 0; role < previous_.size(); ++role) {
      if (previous_[role] == cable_ || (!selected[role] && current[role] != cable_)) {
        previous_[role].clear();
      }
    }
    return true;
  }

  void Release(const Read& read, const Select& select) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (users_ == 0 || --users_ != 0) return;
    const auto current = read();
    for (size_t role = 0; role < previous_.size(); ++role) {
      if (!previous_[role].empty() && current[role] == cable_) {
        select(role, previous_[role]);
      }
    }
    previous_ = {};
    cable_.clear();
  }

 private:
  std::mutex mutex_;
  size_t users_ = 0;
  std::wstring cable_;
  Defaults previous_;
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_MICROPHONE_DEFAULTS_H_
