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
#include <memory>
#include <mutex>
#include <vector>

namespace openremote_native {
// Registration runs on the reader thread. Retire may already have removed a
// screen from its slot and queued disposal when the platform tears down the
// registrar. Track all still-live registrations independently of those slots.
template <class Texture>
class ViewerTextureLifetime {
 public:
  template <class Factory>
  std::shared_ptr<Texture> Register(Factory create) {
    std::lock_guard<std::mutex> guard(lock_);
    if (closed_) return {};
    auto texture = create();
    for (auto& entry : entries_) {
      if (entry.expired()) {
        entry = texture;
        return texture;
      }
    }
    entries_.push_back(texture);
    return texture;
  }

  void Close() {
    std::vector<std::weak_ptr<Texture>> pending;
    {
      std::lock_guard<std::mutex> guard(lock_);
      closed_ = true;
      pending.swap(entries_);
    }
    for (auto& entry : pending) {
      if (auto texture = entry.lock()) Texture::Dispose(texture);
    }
  }

 private:
  std::mutex lock_;
  bool closed_ = false;
  std::vector<std::weak_ptr<Texture>> entries_;
};
}  // namespace openremote_native
