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

#include "linux_x11_clipboard.h"

#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/extensions/Xfixes.h>
#include <poll.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>
#include <future>
#include <mutex>
#include <thread>

namespace openremote_linux {

namespace {

constexpr size_t kClipboardV1Max = 4096;
constexpr size_t kClipboardV2TextMax = 128 << 10;

bool IsValidUtf8NoNul(const std::string& s) {
  auto byte_at = [&](size_t idx) -> unsigned char {
    return static_cast<unsigned char>(s[idx]);
  };
  size_t i = 0;
  while (i < s.size()) {
    const unsigned char c = byte_at(i);
    if (c == 0) return false;
    if (c < 0x80) {
      ++i;
    } else if ((c & 0xe0) == 0xc0) {
      if (i + 1 >= s.size() || (byte_at(i + 1) & 0xc0) != 0x80) return false;
      const uint32_t cp = ((c & 0x1fu) << 6) | (byte_at(i + 1) & 0x3fu);
      if (cp < 0x80) return false;
      i += 2;
    } else if ((c & 0xf0) == 0xe0) {
      if (i + 2 >= s.size() || (byte_at(i + 1) & 0xc0) != 0x80 || (byte_at(i + 2) & 0xc0) != 0x80) return false;
      const uint32_t cp = ((c & 0x0fu) << 12) | ((byte_at(i + 1) & 0x3fu) << 6) | (byte_at(i + 2) & 0x3fu);
      if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) return false;
      i += 3;
    } else if ((c & 0xf8) == 0xf0) {
      if (i + 3 >= s.size() || (byte_at(i + 1) & 0xc0) != 0x80 || (byte_at(i + 2) & 0xc0) != 0x80 ||
          (byte_at(i + 3) & 0xc0) != 0x80) return false;
      const uint32_t cp = ((c & 0x07u) << 18) | ((byte_at(i + 1) & 0x3fu) << 12) |
                          ((byte_at(i + 2) & 0x3fu) << 6) | (byte_at(i + 3) & 0x3fu);
      if (cp < 0x10000 || cp > 0x10ffff) return false;
      i += 4;
    } else {
      return false;
    }
  }
  return true;
}

}  // namespace

struct X11Clipboard::Impl {
  struct ReadResult {
    bool ok = false;
    std::string text;
    std::string revision;
  };
  struct WriteResult {
    bool ok = false;
    std::string revision;
  };
  struct Task {
    enum class Kind { Read, Write, Revision } kind;
    std::string text;
    std::promise<ReadResult> read_prom;
    std::promise<WriteResult> write_prom;
    std::promise<std::string> rev_prom;
  };

  std::mutex mu;
  std::deque<std::shared_ptr<Task>> tasks;
  std::atomic<bool> stop{false};
  std::atomic<bool> ready{false};
  std::thread worker;
  bool started = false;

  void Run(const std::string& display_name) {
    Display* dpy = XOpenDisplay(display_name.empty() ? nullptr : display_name.c_str());
    if (!dpy) return;
    Window root = DefaultRootWindow(dpy);
    Window win = XCreateSimpleWindow(dpy, root, 0, 0, 1, 1, 0, 0, 0);
    XSelectInput(dpy, win, PropertyChangeMask);

    Atom a_clipboard = XInternAtom(dpy, "CLIPBOARD", False);
    Atom a_targets = XInternAtom(dpy, "TARGETS", False);
    Atom a_utf8 = XInternAtom(dpy, "UTF8_STRING", False);
    Atom a_text_plain_utf8 = XInternAtom(dpy, "text/plain;charset=utf-8", False);
    Atom a_text_plain = XInternAtom(dpy, "text/plain", False);
    Atom a_text = XInternAtom(dpy, "TEXT", False);
    Atom a_incr = XInternAtom(dpy, "INCR", False);
    Atom a_prop = XInternAtom(dpy, "OPENREMOTE_CLIPBOARD_DATA", False);

    int fixes_ev = 0, fixes_err = 0;
    const bool has_fixes = XFixesQueryExtension(dpy, &fixes_ev, &fixes_err) != 0;
    if (has_fixes) {
      XFixesSelectSelectionInput(dpy, win, a_clipboard,
                                 XFixesSetSelectionOwnerNotifyMask |
                                     XFixesSelectionWindowDestroyNotifyMask |
                                     XFixesSelectionClientCloseNotifyMask);
    }
    XFlush(dpy);

    uint64_t revision = 1;
    bool owns = false;
    std::string owned_text;
    Window last_owner = XGetSelectionOwner(dpy, a_clipboard);
    ready.store(true, std::memory_order_release);

    auto answer_request = [&](const XSelectionRequestEvent& req) {
      XSelectionEvent reply{};
      reply.type = SelectionNotify;
      reply.requestor = req.requestor;
      reply.selection = req.selection;
      reply.target = req.target;
      reply.time = req.time;
      reply.property = None;
      if (owns && req.selection == a_clipboard) {
        Atom prop = (req.property == None) ? req.target : req.property;
        if (req.target == a_targets) {
          Atom list[] = {a_targets, a_utf8, a_text_plain_utf8, a_text_plain, a_text, XA_STRING};
          XChangeProperty(dpy, req.requestor, prop, XA_ATOM, 32, PropModeReplace,
                          reinterpret_cast<const unsigned char*>(list),
                          static_cast<int>(sizeof(list) / sizeof(list[0])));
          reply.property = prop;
        } else if (req.target == a_utf8 || req.target == a_text_plain_utf8 || req.target == a_text_plain ||
                   req.target == a_text || req.target == XA_STRING) {
          Atom out_type = (req.target == XA_STRING) ? XA_STRING : req.target;
          XChangeProperty(dpy, req.requestor, prop, out_type, 8, PropModeReplace,
                          reinterpret_cast<const unsigned char*>(owned_text.data()),
                          static_cast<int>(owned_text.size()));
          reply.property = prop;
        }
      }
      XSendEvent(dpy, req.requestor, False, 0, reinterpret_cast<XEvent*>(&reply));
      XFlush(dpy);
    };

    auto read_x11_text = [&]() -> std::optional<std::string> {
      if (owns) return owned_text;
      if (XGetSelectionOwner(dpy, a_clipboard) == None) return std::nullopt;
      for (Atom target : {a_utf8, XA_STRING}) {
        XDeleteProperty(dpy, win, a_prop);
        XConvertSelection(dpy, a_clipboard, target, a_prop, win, CurrentTime);
        XFlush(dpy);

        const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(350);
        while (std::chrono::steady_clock::now() < deadline && !stop.load(std::memory_order_acquire)) {
          while (XPending(dpy) > 0) {
            XEvent ev{};
            XNextEvent(dpy, &ev);
            if (ev.type == SelectionRequest) {
              answer_request(ev.xselectionrequest);
            } else if (ev.type == SelectionClear && ev.xselectionclear.selection == a_clipboard) {
              owns = false;
              owned_text.clear();
            } else if (ev.type == SelectionNotify && ev.xselection.selection == a_clipboard) {
              if (ev.xselection.property == None) goto try_next_target;
              Atom actual_type = None;
              int actual_format = 0;
              unsigned long nitems = 0, bytes_after = 0;
              unsigned char* data = nullptr;
              const int rc = XGetWindowProperty(dpy, win, a_prop, 0,
                                                static_cast<long>((kClipboardV2TextMax + 3) / 4), True,
                                                AnyPropertyType, &actual_type, &actual_format,
                                                &nitems, &bytes_after, &data);
              if (rc != Success || !data) goto try_next_target;
              if (actual_type == a_incr || actual_format != 8 || bytes_after > 0 || nitems > kClipboardV2TextMax) {
                XFree(data);
                goto try_next_target;
              }
              std::string text(reinterpret_cast<const char*>(data), nitems);
              XFree(data);
              if (IsValidUtf8NoNul(text)) return text;
              goto try_next_target;
            }
          }
          struct pollfd pfd{};
          pfd.fd = ConnectionNumber(dpy);
          pfd.events = POLLIN;
          ::poll(&pfd, 1, 10);
        }
      try_next_target:
        continue;
      }
      return std::nullopt;
    };

    while (!stop.load(std::memory_order_acquire)) {
      while (XPending(dpy) > 0) {
        XEvent ev{};
        XNextEvent(dpy, &ev);
        if (ev.type == SelectionRequest) {
          answer_request(ev.xselectionrequest);
        } else if (ev.type == SelectionClear) {
          if (ev.xselectionclear.selection == a_clipboard) {
            owns = false;
            owned_text.clear();
          }
        } else if (has_fixes && ev.type == fixes_ev + XFixesSelectionNotify) {
          auto* sev = reinterpret_cast<XFixesSelectionNotifyEvent*>(&ev);
          if (sev->selection == a_clipboard && sev->owner != win) {
            ++revision;
            last_owner = sev->owner;
          }
        }
      }
      if (!has_fixes) {
        Window cur = XGetSelectionOwner(dpy, a_clipboard);
        if (cur != last_owner && cur != win) {
          ++revision;
          last_owner = cur;
        }
      }

      std::shared_ptr<Task> task;
      {
        std::lock_guard<std::mutex> lock(mu);
        if (!tasks.empty()) {
          task = std::move(tasks.front());
          tasks.pop_front();
        }
      }
      if (task) {
        if (task->kind == Task::Kind::Revision) {
          task->rev_prom.set_value(std::to_string(revision));
        } else if (task->kind == Task::Kind::Read) {
          auto text = read_x11_text();
          ReadResult res;
          res.revision = std::to_string(revision);
          if (text && !text->empty()) {
            res.ok = true;
            res.text = std::move(*text);
          }
          task->read_prom.set_value(std::move(res));
        } else if (task->kind == Task::Kind::Write) {
          WriteResult res;
          if (task->text.size() <= kClipboardV2TextMax && IsValidUtf8NoNul(task->text)) {
            owned_text = task->text;
            XSetSelectionOwner(dpy, a_clipboard, win, CurrentTime);
            XFlush(dpy);
            if (XGetSelectionOwner(dpy, a_clipboard) == win) {
              owns = true;
              last_owner = win;
              ++revision;
              res.ok = true;
              res.revision = std::to_string(revision);
            }
          }
          task->write_prom.set_value(std::move(res));
        }
        continue;
      }

      struct pollfd pfd{};
      pfd.fd = ConnectionNumber(dpy);
      pfd.events = POLLIN;
      ::poll(&pfd, 1, 15);
    }

    ready.store(false, std::memory_order_release);
    XDestroyWindow(dpy, win);
    XCloseDisplay(dpy);
  }

  std::optional<ReadResult> SyncRead() {
    if (!ready.load(std::memory_order_acquire)) return std::nullopt;
    auto t = std::make_shared<Task>();
    t->kind = Task::Kind::Read;
    auto fut = t->read_prom.get_future();
    {
      std::lock_guard<std::mutex> lock(mu);
      tasks.push_back(t);
    }
    if (fut.wait_for(std::chrono::milliseconds(800)) != std::future_status::ready) return std::nullopt;
    return fut.get();
  }

  std::optional<WriteResult> SyncWrite(const std::string& text) {
    if (!ready.load(std::memory_order_acquire)) return std::nullopt;
    auto t = std::make_shared<Task>();
    t->kind = Task::Kind::Write;
    t->text = text;
    auto fut = t->write_prom.get_future();
    {
      std::lock_guard<std::mutex> lock(mu);
      tasks.push_back(t);
    }
    if (fut.wait_for(std::chrono::milliseconds(800)) != std::future_status::ready) return std::nullopt;
    return fut.get();
  }

  std::string SyncRevision() {
    if (!ready.load(std::memory_order_acquire)) return {};
    auto t = std::make_shared<Task>();
    t->kind = Task::Kind::Revision;
    auto fut = t->rev_prom.get_future();
    {
      std::lock_guard<std::mutex> lock(mu);
      tasks.push_back(t);
    }
    if (fut.wait_for(std::chrono::milliseconds(500)) != std::future_status::ready) return {};
    return fut.get();
  }
};

X11Clipboard::X11Clipboard() : impl_(new Impl()) {}
X11Clipboard::~X11Clipboard() {
  Stop();
  delete impl_;
}

bool X11Clipboard::Start(const std::string& display_name) {
  Stop();
  impl_->stop.store(false, std::memory_order_release);
  impl_->worker = std::thread([this, display_name]() { impl_->Run(display_name); });
  impl_->started = true;
  // Wait briefly for the X11 clipboard window to initialize.
  for (int i = 0; i < 40 && !impl_->ready.load(std::memory_order_acquire); ++i) {
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
  }
  return impl_->ready.load(std::memory_order_acquire);
}

void X11Clipboard::Stop() {
  if (!impl_ || !impl_->started) return;
  impl_->stop.store(true, std::memory_order_release);
  if (impl_->worker.joinable()) impl_->worker.join();
  impl_->started = false;
}

JsonObject X11Clipboard::HandleV1(const JsonObject& clip) {
  const std::string action = json::Str(clip, "action");
  if (action == "read") {
    auto res = impl_->SyncRead();
    if (res && res->ok && res->text.size() <= kClipboardV1Max) {
      return JsonObject{{"action", "text"}, {"text", res->text}};
    }
    return JsonObject{{"action", "unavailable"}};
  }
  if (action == "write") {
    const std::string text = json::Str(clip, "text");
    if (text.size() <= kClipboardV1Max) {
      auto res = impl_->SyncWrite(text);
      if (res && res->ok) return JsonObject{{"action", "written"}};
    }
    return JsonObject{{"action", "unavailable"}};
  }
  return JsonObject{{"action", "unavailable"}};
}

JsonObject X11Clipboard::HandleV2(const JsonObject& rich_clip) {
  const std::string id = json::Str(rich_clip, "id");
  const std::string action = json::Str(rich_clip, "action");
  JsonObject reply{{"id", id}, {"action", "unavailable"}};

  if (action == "read") {
    const std::string current = impl_->SyncRevision();
    if (current.empty()) return reply;
    reply["revision"] = current;
    const std::string known = json::Str(rich_clip, "revision");
    if (known == "baseline" || known == current) {
      reply["action"] = "unchanged";
      return reply;
    }
    auto res = impl_->SyncRead();
    if (res && res->ok && !res->text.empty() && res->text.size() <= kClipboardV2TextMax) {
      reply["action"] = "data";
      reply["revision"] = res->revision;
      reply["format"] = "text/plain";
      reply["data"] = Base64Encode(reinterpret_cast<const uint8_t*>(res->text.data()), res->text.size());
    }
    return reply;
  }

  if (action == "write") {
    if (json::Str(rich_clip, "format") != "text/plain") return reply;
    auto decoded = Base64Decode(json::Str(rich_clip, "data"));
    if (!decoded || decoded->empty() || decoded->size() > kClipboardV2TextMax) return reply;
    std::string text(reinterpret_cast<const char*>(decoded->data()), decoded->size());
    auto res = impl_->SyncWrite(text);
    if (res && res->ok) {
      reply["action"] = "written";
      reply["revision"] = res->revision;
    }
    return reply;
  }

  return reply;
}

}  // namespace openremote_linux
