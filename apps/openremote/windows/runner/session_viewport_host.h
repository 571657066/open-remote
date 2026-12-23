// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#pragma once
#include <commctrl.h>
#include <map>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

// Flutter 3.50.1 flutter_windows_internal.h. These two exports are in the
// release import library. The additional controller never owns the engine.
struct FlutterDesktopViewControllerProperties { int width, height; };
extern "C" {
FLUTTER_EXPORT FlutterDesktopEngineRef FlutterDesktopEngineForId(int64_t);
FLUTTER_EXPORT FlutterDesktopViewControllerRef FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef, const FlutterDesktopViewControllerProperties*);
}

class SessionViewportHost {
  using Value = flutter::EncodableValue;
  using Channel = flutter::MethodChannel<Value>;
  struct Viewport {
    HWND host, view;
    bool app;
    FlutterDesktopViewControllerRef controller;
    Channel channel;
    SessionViewportHost* owner;
    Viewport(HWND h, bool application, FlutterDesktopViewControllerRef vc, SessionViewportHost* parent)
        : host(h), view(FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(vc))),
          app(application), controller(vc),
          channel(parent->messenger_, "openremote_native/viewport/" +
                  std::to_string(FlutterDesktopViewControllerGetViewId(vc)),
                  &flutter::StandardMethodCodec::GetInstance()), owner(parent) {
      channel.SetMethodCallHandler([this](const auto& call, auto result) {
        Handle(call, std::move(result));
      });
    }
    ~Viewport() {
      RemoveWindowSubclass(view, ViewKeys, 1);
      RemoveWindowSubclass(host, Procedure, 1);
      channel.SetMethodCallHandler(nullptr);
      FlutterDesktopViewControllerDestroy(controller);
    }
    void Layout() {
      RECT r{};
      GetClientRect(host, &r);
      // Keep the DXGI picture above the Flutter texture until a menu opens.
      SetWindowPos(view, HWND_BOTTOM, 0, 0, r.right, r.bottom, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }
    void Notify(const char* method) {
      channel.InvokeMethod(method, std::make_unique<Value>(flutter::EncodableMap{
        {Value("full"), Value(GetPropW(host, L"OpenRemote.Full") != nullptr)},
        {Value("maximized"), Value(IsZoomed(host) != FALSE)}}));
    }
    // The Flutter child, not its top-level owner, receives keyboard focus.
    static LRESULT CALLBACK ViewKeys(HWND h, UINT msg, WPARAM w, LPARAM l, UINT_PTR, DWORD_PTR data) {
      auto* viewport = reinterpret_cast<Viewport*>(data);
      if ((msg == WM_KEYDOWN || msg == WM_KEYUP) &&
          (w == VK_F11 || (w == VK_ESCAPE && GetPropW(viewport->host, L"OpenRemote.Full")))) {
        if (msg == WM_KEYDOWN && !(l & (1L << 30))) PostMessageW(viewport->host, WM_APP + 0x457, 0, 0);
        return 0;
      }
      return DefSubclassProc(h, msg, w, l);
    }
    static LRESULT CALLBACK Procedure(HWND h, UINT msg, WPARAM w, LPARAM l, UINT_PTR, DWORD_PTR data) {
      auto* viewport = reinterpret_cast<Viewport*>(data);
      if (msg == WM_DESTROY) {
        viewport->owner->views_.erase(h);
        return DefSubclassProc(h, msg, w, l);
      }
      LRESULT res = DefSubclassProc(h, msg, w, l);
      if (msg == WM_SIZE || msg == WM_DPICHANGED) {
        viewport->Layout();
        viewport->Notify("state");
      } else if (msg == WM_APP + 0x45a) {
        viewport->channel.InvokeMethod("texture", std::make_unique<Value>(
            reinterpret_cast<int64_t>(GetPropW(h, L"OpenRemote.Texture"))));
      } else if (msg == WM_SETFOCUS) {
        SetFocus(viewport->view);
        viewport->Notify("focus");
      }
      return res;
    }
    void Handle(const flutter::MethodCall<Value>& call, std::unique_ptr<flutter::MethodResult<Value>> result) {
      const auto& op = call.method_name();
      if (op == "state") {
        const auto slot = static_cast<int64_t>(reinterpret_cast<ULONG_PTR>(GetPropW(host, L"OpenRemote.Slot")));
        const auto wid = static_cast<int64_t>(reinterpret_cast<ULONG_PTR>(GetPropW(host, L"OpenRemote.WindowId")));
        const bool backdrop = reinterpret_cast<ULONG_PTR>(GetPropW(host, L"OpenRemote.Backdrop")) != 0;
        result->Success(Value(flutter::EncodableMap{
          {Value("app"),Value(app)},
          {Value("slot"), Value(slot)},
          {Value("texture"), app ? Value(reinterpret_cast<int64_t>(GetPropW(host, L"OpenRemote.Texture"))) : Value()}, {Value("windowId"), Value(wid)},
          {Value("nativeBackdrop"), Value(backdrop)},
          {Value("full"),Value(GetPropW(host,L"OpenRemote.Full")!=nullptr)},
          {Value("maximized"),Value(IsZoomed(host)!=FALSE)}}));
        return;
      }
      if (op == "setDark") {
        bool dark = false;
        if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
          if (auto it = map->find(Value("dark")); it != map->end()) {
            if (const auto* b = std::get_if<bool>(&it->second)) dark = *b;
          }
        }
        PostMessageW(host, WM_APP + 0x458, dark ? 1 : 0, 0);
      } else if (op == "picture" || op == "texture") {
        SendMessageW(host, WM_APP + 0x459, op == "picture", 0);
      } else if (op == "close") PostMessageW(host, WM_CLOSE, 0, 0);
      else if (op == "full") PostMessageW(host, WM_APP + 0x457, 0, 0);
      else if (op == "maximize") PostMessageW(host, WM_SYSCOMMAND, IsZoomed(host)?SC_RESTORE:SC_MAXIMIZE, 0);
      else if (op == "minimize") PostMessageW(host, WM_SYSCOMMAND, SC_MINIMIZE, 0);
      else if (op == "drag" && !GetPropW(host,L"OpenRemote.Full")) {
        ReleaseCapture();
        PostMessageW(host, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos());
      }
      result->Success();
    }
  };
  flutter::BinaryMessenger* messenger_;
  Channel mount_;
  std::map<HWND, std::unique_ptr<Viewport>> views_;

 public:
  explicit SessionViewportHost(flutter::BinaryMessenger* messenger)
      : messenger_(messenger), mount_(messenger, "openremote_native/mount", &flutter::StandardMethodCodec::GetInstance()) {
    mount_.SetMethodCallHandler([this](const auto& call, auto result) {
      const auto& args = std::get<flutter::EncodableList>(*call.arguments());
      HWND host = reinterpret_cast<HWND>(args[0].LongValue());
      wchar_t type[128]{};
      if (GetWindowThreadProcessId(host, nullptr) != GetCurrentThreadId() ||
          !GetClassNameW(host, type, 128) || views_.count(host)) {
        result->Success();
        return;
      }
      const bool app = wcscmp(type, L"OpenRemoteAppWindow") == 0;
      if (!app && wcscmp(type, L"OpenRemoteMultiScreen") != 0) {
        result->Error("host", "Invalid session window");
        return;
      }
      RECT r{};
      GetClientRect(host, &r);
      const FlutterDesktopViewControllerProperties props{static_cast<int>(r.right), static_cast<int>(r.bottom)};
      auto vc = FlutterDesktopEngineCreateViewController(FlutterDesktopEngineForId(args[1].LongValue()), &props);
      if (!vc) { result->Error("view", "Cannot add Flutter view"); return; }
      auto viewport = std::make_unique<Viewport>(host, app, vc, this);
      SetParent(viewport->view, host);
      if (GetParent(viewport->view) != host ||
          !SetWindowSubclass(viewport->view, Viewport::ViewKeys, 1, reinterpret_cast<DWORD_PTR>(viewport.get())) ||
          !SetWindowSubclass(host, Viewport::Procedure, 1, reinterpret_cast<DWORD_PTR>(viewport.get()))) {
        result->Error("parent", "Cannot attach Flutter view");
        return;
      }
      viewport->Layout();
      views_.emplace(host, std::move(viewport));
      FlutterDesktopViewControllerForceRedraw(vc);
      result->Success();
    });
  }
  ~SessionViewportHost() { mount_.SetMethodCallHandler(nullptr); }
};
