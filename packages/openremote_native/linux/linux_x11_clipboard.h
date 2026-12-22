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
