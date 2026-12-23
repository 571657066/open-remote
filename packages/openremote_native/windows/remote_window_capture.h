// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
