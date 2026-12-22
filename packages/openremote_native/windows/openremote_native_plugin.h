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

#ifndef FLUTTER_PLUGIN_OPENREMOTE_NATIVE_PLUGIN_H_
#define FLUTTER_PLUGIN_OPENREMOTE_NATIVE_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <memory>
#include <optional>
#include <string>

#include "keyboard_hook.h"
#include "remote_channel.h"
#include "remote_cursor_win.h"

namespace openremote_native {

// Windows side of openremote_native: reports the OS build, applies the Windows 11
// Mica backdrop, and can hide the system caption (immersive title bar) so
// Flutter draws its own, with native minimize / maximize / close / drag.
class OpenRemoteNativePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  explicit OpenRemoteNativePlugin(flutter::PluginRegistrarWindows* registrar);
  virtual ~OpenRemoteNativePlugin();

  OpenRemoteNativePlugin(const OpenRemoteNativePlugin&) = delete;
  OpenRemoteNativePlugin& operator=(const OpenRemoteNativePlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  HWND Window() const;

  void EnsureTrayIcon(HWND hwnd);
  void UpdateTrayTip();
  void RemoveTrayIcon();
  void ShowFromTray(HWND hwnd);
  void ShowTrayHint(const std::wstring& title, const std::wstring& body);
  void ShowTrayMenu(HWND hwnd);
  const wchar_t* AppNameW() const;

  // Top-level window messages; handles the hidden caption and tray behavior.
  std::optional<LRESULT> HandleWindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);
  void AttachCursorSubclass();
  void DetachCursorSubclass();
  static LRESULT CALLBACK CursorSubclassProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                                             UINT_PTR subclass_id, DWORD_PTR ref_data);

  flutter::PluginRegistrarWindows* registrar_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  int proc_delegate_id_ = -1;
  HWND cursor_view_hwnd_ = nullptr;
  HCURSOR active_remote_cursor_ = nullptr;
  RemoteCursorCache cursor_cache_;
  bool immersive_ = false;
  bool was_maximized_ = false;
  // Minimum/maximum window size in logical pixels (configureWindow); 0 = none.
  bool resizable_ = true;
  int min_width_ = 0;
  int min_height_ = 0;
  int max_width_ = 0;
  int max_height_ = 0;
  // Borderless full screen over the window's monitor, and what to restore.
  bool fullscreen_ = false;
  LONG_PTR saved_style_ = 0;
  WINDOWPLACEMENT saved_placement_{sizeof(WINDOWPLACEMENT)};
  bool drop_enabled_ = false;
  bool drop_ole_initialized_ = false;
  void* drop_target_ = nullptr;
  // Close-to-tray preference and active shell notification icon.
  bool close_to_tray_ = false;
  bool allow_close_ = false;
  bool chinese_ = true;
  std::string terminal_peers_;
  HWND tray_hwnd_ = nullptr;
  // openremote_native/remote: remote sessions of this engine.
  std::unique_ptr<RemoteChannel> remote_;
  // openremote_native/keyboard: system shortcuts for a controlled remote.
  std::unique_ptr<KeyboardHook> keyboard_;
};

}  // namespace openremote_native

#endif  // FLUTTER_PLUGIN_OPENREMOTE_NATIVE_PLUGIN_H_
