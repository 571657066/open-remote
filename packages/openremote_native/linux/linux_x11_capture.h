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

// X11 RandR monitor enumeration + XDamage + MIT-SHM capture (with GetImage fallback).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace openremote_linux {

struct MonitorInfo {
  std::string id;
  std::string name;
  int x = 0;
  int y = 0;
  int width = 0;
  int height = 0;
  bool primary = false;
  int refresh_millihz = 60000;
};

struct CapturedFrame {
  int width = 0;
  int height = 0;
  int stride = 0;
  std::vector<uint8_t> bgra;
};

class X11Capture {
 public:
  X11Capture();
  ~X11Capture();

  X11Capture(const X11Capture&) = delete;
  X11Capture& operator=(const X11Capture&) = delete;

  bool Open(const std::string& display_name = {});
  void Close();

  bool IsOpen() const;
  const std::string& capture_name() const { return capture_name_; }

  std::vector<MonitorInfo> Monitors();
  bool SelectMonitor(const std::string& id);
  MonitorInfo ActiveMonitor() const;

  // Waits up to timeout_ms for XDamage/RandR events on the X11 socket.
  // Returns true if damage or layout change arrived (or DAMAGE is unavailable).
  bool WaitForDamage(int timeout_ms, bool* layout_changed = nullptr);

  // Grabs the active monitor into out_frame (32-bit BGRA).
  // When draw_cursor is true, composites the current XFixes cursor onto the image.
  bool Grab(CapturedFrame& out_frame, bool draw_cursor);

 private:
  struct Impl;
  Impl* impl_ = nullptr;
  std::string capture_name_ = "X11";
};

std::string SanitizeDisplayId(const std::string& raw, int fallback_index);

}  // namespace openremote_linux
