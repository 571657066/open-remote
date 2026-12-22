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

// XTest keyboard and mouse input injector on a dedicated X11 connection/thread.
#pragma once

#include "linux_json.h"
#include "linux_x11_capture.h"

#include <cstdint>
#include <string>

namespace openremote_linux {

class X11Input {
 public:
  X11Input();
  ~X11Input();

  X11Input(const X11Input&) = delete;
  X11Input& operator=(const X11Input&) = delete;

  bool Start(const std::string& display_name = {});
  void Stop();

  void SetMonitor(const MonitorInfo& monitor);
  void SetEnabled(bool enabled);
  void Handle(const JsonObject& input);
  void ReleaseAll();

 private:
  struct Impl;
  Impl* impl_ = nullptr;
};

// Pure helpers exposed for unit tests.
uint32_t BrowserCodeToX11KeySym(const std::string& code);
int OpenRemoteButtonToX11(int button);
uint32_t UnicodeCodepointToKeySym(uint32_t cp);

struct WheelAccumulator {
  double x = 0.0;
  double y = 0.0;

  // Returns (horizontal_notches, vertical_notches). Positive vertical scrolls down (X11 button 5).
  std::pair<int, int> Push(int dx, int dy);
};

}  // namespace openremote_linux
