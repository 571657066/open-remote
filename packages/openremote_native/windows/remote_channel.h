// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
