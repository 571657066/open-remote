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

// XFixes cursor shape & pointer position streamer (hostio cursor-v1 protocol).
#pragma once

#include "linux_json.h"
#include "linux_x11_capture.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace openremote_linux {

class X11Cursor {
 public:
  using Callback = std::function<void(const JsonObject& cursor_message)>;

  X11Cursor();
  ~X11Cursor();

  X11Cursor(const X11Cursor&) = delete;
  X11Cursor& operator=(const X11Cursor&) = delete;

  bool Start(const std::string& display_name, MonitorInfo monitor, Callback on_state);
  void SetMonitor(const MonitorInfo& monitor);
  void Stop();

 private:
  struct Impl;
  Impl* impl_ = nullptr;
};

// Pure helpers exposed for unit tests.
void ArgbPremulToRgba(const uint32_t* argb, size_t count, std::vector<uint8_t>& out_rgba);
std::vector<uint8_t> EncodeRgbaPng(uint32_t width, uint32_t height, const uint8_t* rgba);

}  // namespace openremote_linux
