// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
