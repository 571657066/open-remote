// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#ifndef OPENREMOTE_NATIVE_REMOTE_APPS_H_
#define OPENREMOTE_NATIVE_REMOTE_APPS_H_

#include <functional>
#include <string>

#include <flutter/encodable_value.h>

namespace openremote_native::remote_apps {

// Call on a background thread. Opens a fresh STA for Shell and WIC calls.
flutter::EncodableList Catalog();

struct Outcome {
  std::string status;
  std::string error;
};

Outcome Launch(const std::string& app_id, const std::function<bool()>& authorized);

}  // namespace openremote_native::remote_apps
#endif
