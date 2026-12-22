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

// Windows single-window enumeration, WGC HWND capture with PrintWindow fallback,
// affiliated same-process popup/context-menu compositing, and SetWindowPos resize/focus.
#ifndef OPENREMOTE_NATIVE_REMOTE_WINDOW_CAPTURE_H_
#define OPENREMOTE_NATIVE_REMOTE_WINDOW_CAPTURE_H_

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <flutter/encodable_value.h>

#include <array>
#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>

namespace openremote_native {

class WindowCaptureManager {
 public:
  using SendVideo = std::function<bool(uint8_t kind, const uint8_t* data, size_t size)>;
  using SendControl = std::function<void(const flutter::EncodableMap&)>;

  WindowCaptureManager();
  ~WindowCaptureManager();
  WindowCaptureManager(const WindowCaptureManager&) = delete;
  WindowCaptureManager& operator=(const WindowCaptureManager&) = delete;

  // Handles window-list-request, window-start, window-stop, window-rate,
  // window-keyframe, window-resize, window-focus from the host agent.
  void Handle(const flutter::EncodableMap& command, const SendVideo& send_video, const SendControl& send_control);

  // Kicks an immediate affiliated popup scan for the lane owning [window_id].
  void NotifyInteraction(uint64_t window_id);

  // Returns the active screen-space capture canvas rect (expanded when a popup
  // overflows the main window) for accurate input coordinate mapping.
  bool GetActiveCanvasRect(uint64_t window_id, RECT* out) const;

  // Marks whether Windows is currently on a secure desktop (Winlogon / UAC).
  void SetSecureDesktop(bool secure);

  // Stops all active window capture threads.
  void StopAll();

  // Enumerates shareable top-level windows and deduplicated 32x32 PNG base64 icons,
  // skipping any icon keys already present in [known_icons].
  static void Enumerate(flutter::EncodableList* windows_out, flutter::EncodableMap* icons_out,
                        const std::set<std::string>& known_icons = {});

  // Resizes [hwnd] to [logical_width]x[logical_height] (in DIPs), preserving DWM frame borders.
  static bool ResizeWindow(HWND hwnd, int logical_width, int logical_height, int* out_w = nullptr, int* out_h = nullptr);

  // Brings [hwnd] to front unless a same-process popup/menu is active under [screen_pt].
  static void FocusWindow(HWND hwnd);

 private:
  static constexpr size_t kMaxWindowSlots = 8;
  struct Lane;
  mutable std::mutex lanes_mu_;
  std::array<std::unique_ptr<Lane>, kMaxWindowSlots> lanes_;
  std::atomic<bool> secure_desktop_{false};
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_WINDOW_CAPTURE_H_
