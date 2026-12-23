// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// Native X11 CLIPBOARD text bridge (supports clipboard-v1 and clipboard-v2).
#pragma once

#include "linux_json.h"

#include <optional>
#include <string>

namespace openremote_linux {

class X11Clipboard {
 public:
  X11Clipboard();
  ~X11Clipboard();

  X11Clipboard(const X11Clipboard&) = delete;
  X11Clipboard& operator=(const X11Clipboard&) = delete;

  bool Start(const std::string& display_name = {});
  void Stop();

  // Synchronous request/reply helpers matching hostio clipboard protocols.
  JsonObject HandleV1(const JsonObject& clip);
  JsonObject HandleV2(const JsonObject& rich_clip);

 private:
  struct Impl;
  Impl* impl_ = nullptr;
};

}  // namespace openremote_linux
