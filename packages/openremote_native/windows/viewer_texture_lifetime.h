// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
