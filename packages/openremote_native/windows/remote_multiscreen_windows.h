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

#ifndef OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_WINDOWS_H_
#define OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_WINDOWS_H_

#include <windowsx.h>

#include <algorithm>
#include <array>
#include <map>
#include <set>

#include "remote_channel_internal.h"
#include "remote_json.h"
#include "remote_media.h"
#include "detached_session_window.h"

namespace openremote_native {

class MultiScreenWindows : public std::enable_shared_from_this<MultiScreenWindows> {
 public:
  using Input = std::function<void(const flutter::EncodableMap&)>;
  using Closed = std::function<void(int, uint32_t)>;
  DetachedSessionWindow::Session session;
  void Stats(const flutter::EncodableMap& value) {
    session.rtt=static_cast<int>(json::Num(value,"rtt",-1));
  }
  using Viewport = std::function<void(const flutter::EncodableMap&)>;
  // Where the picture window of [slot] goes; null: its window is closing.
  using Host = std::function<void(int slot, HWND window, const RECT& picture)>;

  ~MultiScreenWindows() { Close(); }

  void Show(const flutter::EncodableMap& state, bool control, Input input, Closed closed, Viewport viewport,
            Host host, const flutter::EncodableMap& options) {
    using channel_internal::Wide;
    if (json::Num(options,"epoch")!=json::Num(state,"epoch")) return;
    const auto* field=json::Field(options,"slots");
    const auto* selected=field?std::get_if<flutter::EncodableList>(field):nullptr;
    if (!selected) return;
    std::set<int> wanted;
    for (auto& v:*selected) if (const auto* slot=std::get_if<int32_t>(&v)) wanted.insert(*slot);
    for (auto& w:windows_) if (w && !wanted.count(w->slot)) {
      if(host_) host_(w->slot,nullptr,{});
      ::DestroyWindow(w->handle);
      w.reset();
    }
    const auto* titles=json::Map(options,"titles");
    const auto* numbers=json::Map(options,"numbers");
    epoch_ = static_cast<uint32_t>(json::Num(state, "epoch"));
    const auto list = state.find(channel_internal::V("tiles"));
    const auto* tiles = list == state.end() ? nullptr : std::get_if<flutter::EncodableList>(&list->second);
    if (!epoch_ || !tiles || tiles->size() < 2 || !Register()) return;
    control_ = control;
    input_ = std::move(input);
    closed_ = std::move(closed);
    viewport_ = std::move(viewport);
    host_ = std::move(host);
    HINSTANCE instance = ::GetModuleHandleW(nullptr);
    RECT work{80, 80, 1360, 840};
    ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    const int count = static_cast<int>(tiles->size());
    const int cols = (std::min)((std::max)(count, 1), 2);
    const int rows = (count + cols - 1) / cols;
    const int gap = 16;
    const double cell_w = (std::max)(360.0, double(work.right - work.left - gap * (cols + 1)) / cols);
    const double cell_h = (std::max)(240.0, double(work.bottom - work.top - gap * (rows + 1)) / rows);
    int placed = 0;
    for (const auto& value : *tiles) {
      const auto* tile = std::get_if<flutter::EncodableMap>(&value);
      if (!tile) continue;
      const int slot = static_cast<int>(json::Num(*tile, "slot"));
      if (slot < 0 || slot >= static_cast<int>(windows_.size()) || !wanted.count(slot) || windows_[slot]) continue;
      const double width = json::Num(*tile, "width"), height = json::Num(*tile, "height");
      if (width <= 0 || height <= 0) continue;
      auto window = std::make_unique<Window>();
      window->slot = slot;
      window->owner = this;
      window->id = json::Str(*tile, "id");
      window->aspect = width / height;
      const double max_w = (std::min)(880.0, cell_w);
      const double max_h = (std::max)(180.0, cell_h - 40.0);
      const double content_w = (std::min)(max_w, max_h * window->aspect);
      const int initial_w = static_cast<int>(content_w);
      const int initial_h = static_cast<int>(content_w / window->aspect) + 40;
      const int col = placed % cols;
      const int row = placed / cols;
      const int pos_x = work.left + gap + static_cast<int>(col * (cell_w + gap) + (cell_w - initial_w) / 2);
      const int pos_y = work.top + gap + static_cast<int>(row * (cell_h + gap) + (cell_h - initial_h) / 2);
      ++placed;
      const auto caption = session.Title(titles ? json::Str(*titles,std::to_string(slot).c_str()) : "");
      window->handle = ::CreateWindowExW(0, ClassName(), caption.c_str(),
                                       DetachedSessionWindow::Style, pos_x, pos_y,
                                       initial_w, initial_h, nullptr, nullptr, instance, window.get());
      if (!window->handle) {
        Close();
        if (closed_) closed_(slot,epoch_);
        return;
      }
      const int number=numbers?static_cast<int>(json::Num(*numbers,std::to_string(slot).c_str())):slot;
      ::SetPropW(window->handle, L"OpenRemote.Slot", reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(slot)));
      window->chrome.Install(window->handle,session,"display-"+std::to_string(number),caption,
          json::Bool(options,"tile")?static_cast<int>(std::distance(wanted.begin(),wanted.find(slot))):-1);
      ::ShowWindow(window->handle, SW_SHOWNOACTIVATE);
      ::SetWindowPos(window->handle, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      windows_[slot] = std::move(window);
      ReportViewport(*windows_[slot]);
      HostPicture(*windows_[slot]);
    }
    if (windows_[0] && windows_[0]->handle) {
      ::ShowWindow(windows_[0]->handle, SW_SHOW);
      ::SetForegroundWindow(windows_[0]->handle);
    }
    visible_ = true;
  }

  bool UpdateLayout(const flutter::EncodableMap& state) {
    using channel_internal::V;
    const auto epoch = static_cast<uint32_t>(json::Num(state, "epoch"));
    const auto list = state.find(V("tiles"));
    const auto* tiles = list == state.end() ? nullptr : std::get_if<flutter::EncodableList>(&list->second);
    if (!visible() || !epoch || !tiles || tiles->size() < 2 ||
        tiles->size() > windows_.size()) return false;
    for (size_t i = 0; i < windows_.size(); ++i) {
      if (i >= tiles->size()) {
        if (windows_[i]) return false;
        continue;
      }
      const auto* tile = std::get_if<flutter::EncodableMap>(&(*tiles)[i]);
      if (!windows_[i]) continue;
      if (!tile || windows_[i]->id != json::Str(*tile, "id")) return false;
      const double width = json::Num(*tile, "width"), height = json::Num(*tile, "height");
      if (width <= 0 || height <= 0) return false;
      windows_[i]->aspect = width / height;
      ::InvalidateRect(windows_[i]->handle, nullptr, FALSE);
      HostPicture(*windows_[i]);
    }
    epoch_ = epoch;
    return true;
  }

  bool visible() const { return visible_; }

  void Close() {
    visible_ = false;
    for (auto& window : windows_) {
      if (!window) continue;
      if (host_) host_(window->slot, nullptr, {});
      ::DestroyWindow(window->handle);
      window.reset();
    }
  }

 private:
  struct Window {
    MultiScreenWindows* owner = nullptr;
    HWND handle = nullptr;
    int slot = 0;
    std::string id;
    double aspect = 1;
    std::set<std::string> keys;
    std::set<int> buttons;
    DetachedSessionWindow chrome;
  };

  static const wchar_t* ClassName() { return L"OpenRemoteMultiScreen"; }

  static bool Register() {
    static const bool ok = [] {
      WNDCLASSW info{};
      info.style = CS_DBLCLKS;
      info.lpfnWndProc = Dispatch;
      info.hInstance = ::GetModuleHandleW(nullptr);
      info.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
      info.lpszClassName = ClassName();
      return ::RegisterClassW(&info) != 0 || ::GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
    }();
    return ok;
  }

  static RECT Picture(const Window& window) {
    RECT client{};
    ::GetClientRect(window.handle, &client);
    const LONG top=DetachedSessionWindow::Height(window.handle);
    client.bottom=(std::max)(0L,client.bottom-top);
    const LONG width = static_cast<LONG>((std::min)(static_cast<double>(client.right), client.bottom * window.aspect));
    const LONG height = static_cast<LONG>(width / window.aspect);
    return {(client.right-width)/2, top+(client.bottom-height)/2,
            (client.right+width)/2, top+(client.bottom+height)/2};
  }

  void ReportViewport(const Window& window) {
    using channel_internal::V;
    using flutter::EncodableValue;
    if (!viewport_) return;
    RECT client{};
    if (!::GetClientRect(window.handle, &client) || client.right <= 0 || client.bottom <= 0) return;
    const double scale = ::GetDpiForWindow(window.handle) / 96.0;
    if (scale <= 0) return;
    viewport_({{V("kind"),V("multiscreen-viewport")}, {V("display"),EncodableValue(window.id)},
               {V("slot"),EncodableValue(window.slot)}, {V("epoch"),EncodableValue(int64_t{epoch_})},
               {V("width"),EncodableValue(client.right / scale)},
               {V("height"),EncodableValue((client.bottom - DetachedSessionWindow::Height(window.handle)) / scale)}, {V("scale"),EncodableValue(scale)}});
  }

  void HostPicture(const Window& window) {
    if (host_) host_(window.slot, window.handle, window.chrome.picture ? Picture(window) : RECT{});
  }

  static void Paint(Window& window) {
    PAINTSTRUCT paint;
    HDC dc = ::BeginPaint(window.handle, &paint);
    ::FillRect(dc, &paint.rcPaint, reinterpret_cast<HBRUSH>(::GetStockObject(BLACK_BRUSH)));
    ::EndPaint(window.handle, &paint);
  }

  static std::string KeyName(WPARAM key, LPARAM flags) {
    if (key >= 'A' && key <= 'Z') return "Key" + std::string(1, static_cast<char>(key));
    if (key >= '0' && key <= '9') return "Digit" + std::string(1, static_cast<char>(key));
    if (key >= VK_F1 && key <= VK_F24) return "F" + std::to_string(key-VK_F1+1);
    if (key >= VK_NUMPAD0 && key <= VK_NUMPAD9) return "Numpad" + std::to_string(key-VK_NUMPAD0);
    const bool extended = (flags & (1 << 24)) != 0;
    if (key == VK_CONTROL) return extended ? "ControlRight" : "ControlLeft";
    if (key == VK_MENU) return extended ? "AltRight" : "AltLeft";
    if (key == VK_SHIFT)
      return ::MapVirtualKeyW((flags >> 16) & 255, MAPVK_VSC_TO_VK_EX) == VK_RSHIFT ? "ShiftRight" : "ShiftLeft";
    if (key == VK_RETURN) return extended ? "NumpadEnter" : "Enter";
    static const std::map<WPARAM, const char*> names{
        {VK_ESCAPE,"Escape"}, {VK_BACK,"Backspace"}, {VK_SPACE,"Space"}, {VK_TAB,"Tab"},
        {VK_LEFT,"ArrowLeft"}, {VK_RIGHT,"ArrowRight"}, {VK_UP,"ArrowUp"}, {VK_DOWN,"ArrowDown"},
        {VK_HOME,"Home"}, {VK_END,"End"}, {VK_PRIOR,"PageUp"}, {VK_NEXT,"PageDown"},
        {VK_INSERT,"Insert"}, {VK_DELETE,"Delete"}, {VK_LWIN,"MetaLeft"}, {VK_RWIN,"MetaRight"},
        {VK_CAPITAL,"CapsLock"}, {VK_NUMLOCK,"NumLock"}, {VK_APPS,"ContextMenu"},
        {VK_OEM_1,"Semicolon"}, {VK_OEM_PLUS,"Equal"}, {VK_OEM_COMMA,"Comma"}, {VK_OEM_MINUS,"Minus"},
        {VK_OEM_PERIOD,"Period"}, {VK_OEM_2,"Slash"}, {VK_OEM_3,"Backquote"}, {VK_OEM_4,"BracketLeft"},
        {VK_OEM_5,"Backslash"}, {VK_OEM_6,"BracketRight"}, {VK_OEM_7,"Quote"}, {VK_OEM_102,"IntlBackslash"},
        {VK_DIVIDE,"NumpadDivide"}, {VK_MULTIPLY,"NumpadMultiply"}, {VK_SUBTRACT,"NumpadSubtract"},
        {VK_ADD,"NumpadAdd"}, {VK_DECIMAL,"NumpadDecimal"}, {VK_SNAPSHOT,"PrintScreen"}};
    const auto it = names.find(key);
    return it == names.end() ? std::string() : std::string(it->second);
  }

  void Key(const std::string& name, bool down) {
    using channel_internal::V;
    using flutter::EncodableValue;
    input_({{V("kind"),V("key")}, {V("key"),EncodableValue(name)}, {V("down"),EncodableValue(down)}});
  }

  bool Pointer(Window& source, POINT point, flutter::EncodableMap command, bool strict = false) {
    using channel_internal::V;
    using flutter::EncodableValue;
    if (!control_) return false;
    Window* target = &source;
    const HWND hit = ::GetAncestor(::WindowFromPoint(point), GA_ROOT);
    for (const auto& window : windows_) if (window && window->handle == hit) target = window.get();
    ::ScreenToClient(target->handle, &point);
    const auto rect = Picture(*target);
    if (rect.right <= rect.left || rect.bottom <= rect.top || (strict && !::PtInRect(&rect, point))) return false;
    command[V("x")] = EncodableValue(std::clamp(double(point.x-rect.left)/(rect.right-rect.left), 0.0, 1.0));
    command[V("y")] = EncodableValue(std::clamp(double(point.y-rect.top)/(rect.bottom-rect.top), 0.0, 1.0));
    command[V("targetDisplay")] = EncodableValue(target->id);
    command[V("multiScreenEpoch")] = EncodableValue(int64_t{epoch_});
    input_(command);
    return true;
  }

  static LRESULT CALLBACK Dispatch(HWND handle, UINT msg, WPARAM wp, LPARAM lp) {
    using channel_internal::V;
    using flutter::EncodableValue;
    if (msg == WM_NCCREATE) {
      const auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
      ::SetWindowLongPtrW(handle, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(created->lpCreateParams));
      return TRUE;
    }
    auto* window = reinterpret_cast<Window*>(::GetWindowLongPtrW(handle, GWLP_USERDATA));
    if (!window || !window->handle) return ::DefWindowProcW(handle, msg, wp, lp);
    if(auto reply=window->chrome.Handle(msg,wp,lp)) return *reply;
    auto& owner = *window->owner;
    POINT point{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    switch (msg) {
      case DetachedSessionWindow::kMsgPicture:
        window->chrome.picture = wp != 0;
        owner.HostPicture(*window);
        return 0;
      case WM_PAINT: Paint(*window); return 0;
      case WM_SIZE:
        ::InvalidateRect(handle, nullptr, FALSE);
        owner.ReportViewport(*window);
        if (wp != SIZE_MINIMIZED) owner.HostPicture(*window);
        break;
      case WM_DPICHANGED: {
        const auto* r = reinterpret_cast<const RECT*>(lp);
        ::SetWindowPos(handle, nullptr, r->left, r->top, r->right-r->left, r->bottom-r->top,
                       SWP_NOZORDER | SWP_NOACTIVATE);
        owner.ReportViewport(*window);
        return 0;
      }
      case WM_CLOSE: {
        if (owner.closed_) owner.closed_(window->slot,owner.epoch_);
        return 0;
      }
      case WM_KEYDOWN: case WM_SYSKEYDOWN: case WM_KEYUP: case WM_SYSKEYUP: {
        const bool down = msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN;
        const auto name = KeyName(wp, lp);
        if (!owner.control_ || name.empty()) break;
        if (down) window->keys.insert(name);
        else if (window->keys.erase(name) == 0) return 0;
        owner.Key(name, down);
        return 0;
      }
      case WM_KILLFOCUS:
        for (const auto& name : window->keys) owner.Key(name, false);
        window->keys.clear();
        break;
      case WM_CAPTURECHANGED:
        if (!window->buttons.empty()) owner.input_({{V("kind"),V("release")}});
        window->buttons.clear();
        break;
      case WM_SETCURSOR: {
        if (LOWORD(lp) == HTCLIENT) {
          POINT cursor_pt{};
          if (::GetCursorPos(&cursor_pt) && ::ScreenToClient(handle, &cursor_pt) &&
              cursor_pt.y >= DetachedSessionWindow::Height(handle)) {
            if (HCURSOR c = owner.session.active_cursor ? owner.session.active_cursor->load() : nullptr) {
              ::SetCursor(c);
              return TRUE;
            }
          }
        }
        break;
      }
      case WM_MOUSEMOVE:
        ::ClientToScreen(handle, &point);
        owner.Pointer(*window, point, {{V("kind"),V("move")}}, window->buttons.empty());
        return 0;
      case WM_MOUSEWHEEL: case WM_MOUSEHWHEEL: {
        const int delta = -GET_WHEEL_DELTA_WPARAM(wp)/2;
        owner.Pointer(*window, point, {{V("kind"),V("wheel")},
                       {V("dx"),EncodableValue(msg == WM_MOUSEHWHEEL ? delta : 0)},
                       {V("dy"),EncodableValue(msg == WM_MOUSEWHEEL ? delta : 0)}}, true);
        return 0;
      }
      case WM_LBUTTONDOWN: case WM_MBUTTONDOWN: case WM_RBUTTONDOWN:
      case WM_LBUTTONDBLCLK: case WM_MBUTTONDBLCLK: case WM_RBUTTONDBLCLK:
      case WM_LBUTTONUP: case WM_MBUTTONUP: case WM_RBUTTONUP: {
        const int button = msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP || msg == WM_LBUTTONDBLCLK ? 0 :
                           msg == WM_MBUTTONDOWN || msg == WM_MBUTTONUP || msg == WM_MBUTTONDBLCLK ? 1 : 2;
        const bool down = msg != WM_LBUTTONUP && msg != WM_MBUTTONUP && msg != WM_RBUTTONUP;
        if (!down && window->buttons.erase(button) == 0) break;
        ::ClientToScreen(handle, &point);
        if (owner.Pointer(*window, point, {{V("kind"),V("click")}, {V("button"),EncodableValue(button)},
                                          {V("down"),EncodableValue(down)}}, down) && down) {
          window->buttons.insert(button);
          ::SetCapture(handle);
        }
        if (!down && window->buttons.empty() && ::GetCapture() == handle) ::ReleaseCapture();
        return 0;
      }
    }
    return ::DefWindowProcW(handle, msg, wp, lp);
  }

  std::array<std::unique_ptr<Window>, 4> windows_;
  std::atomic<bool> visible_{false};
  uint32_t epoch_ = 0;
  bool control_ = false;
  Input input_;
  Closed closed_;
  Viewport viewport_;
  Host host_;
};

}  // namespace openremote_native

#endif
