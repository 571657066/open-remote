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

// `openremote_native/remote` on Windows: remote sessions for one Flutter
// engine, like the macOS plugin. Session windows run viewers (their
// textures belong to that engine); the main window runs the host.
#ifndef OPENREMOTE_NATIVE_REMOTE_CHANNEL_H_
#define OPENREMOTE_NATIVE_REMOTE_CHANNEL_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <map>
#include <memory>
#include <string>

struct IDXGIAdapter;

namespace openremote_native {

class ViewerSession;
class HostSession;

class RemoteChannel {
 public:
  explicit RemoteChannel(flutter::PluginRegistrarWindows* registrar);
  ~RemoteChannel();  // Ends this engine's sessions.

 private:
  IDXGIAdapter* Adapter();
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  flutter::TextureRegistrar* textures_;
  flutter::PluginRegistrarWindows* registrar_;
  // The GPU Flutter renders with (null: unknown), asked for when the first
  // viewer starts: during plugin registration a session window's engine is
  // still starting and asking then crashed it. Never released: it lives as
  // long as the engine.
  IDXGIAdapter* adapter_ = nullptr;
  bool adapter_asked_ = false;
  // Shared with posted tasks: false once this channel is gone.
  std::shared_ptr<bool> alive_;
  std::map<std::string, std::shared_ptr<ViewerSession>> viewers_;
  std::map<std::string, std::shared_ptr<HostSession>> hosts_;
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_CHANNEL_H_
