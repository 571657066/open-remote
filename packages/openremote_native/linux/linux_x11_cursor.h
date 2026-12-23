// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
