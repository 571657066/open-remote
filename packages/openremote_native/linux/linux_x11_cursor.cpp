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

#include "linux_x11_cursor.h"

#include <X11/Xlib.h>
#include <X11/extensions/Xfixes.h>
#include <zlib.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>

namespace openremote_linux {

namespace {

uint32_t PngCrc32(const uint8_t* data, size_t len) {
  return static_cast<uint32_t>(crc32(0L, data, static_cast<uInt>(len)));
}

void AppendBE32(std::vector<uint8_t>& out, uint32_t v) {
  out.push_back(static_cast<uint8_t>((v >> 24) & 0xff));
  out.push_back(static_cast<uint8_t>((v >> 16) & 0xff));
  out.push_back(static_cast<uint8_t>((v >> 8) & 0xff));
  out.push_back(static_cast<uint8_t>(v & 0xff));
}

void AppendChunk(std::vector<uint8_t>& out, const char type[4], const uint8_t* data, size_t len) {
  AppendBE32(out, static_cast<uint32_t>(len));
  const size_t start = out.size();
  out.insert(out.end(), type, type + 4);
  if (len > 0) out.insert(out.end(), data, data + len);
  const uint32_t crc = PngCrc32(out.data() + start, out.size() - start);
  AppendBE32(out, crc);
}

std::vector<uint8_t> DownscaleHalfRgba(uint32_t w, uint32_t h, const uint8_t* rgba, uint32_t& nw, uint32_t& nh) {
  nw = std::max<uint32_t>(1, w / 2);
  nh = std::max<uint32_t>(1, h / 2);
  std::vector<uint8_t> out(static_cast<size_t>(nw) * nh * 4);
  for (uint32_t y = 0; y < nh; ++y) {
    for (uint32_t x = 0; x < nw; ++x) {
      uint32_t sum[4] = {0, 0, 0, 0};
      uint32_t cnt = 0;
      for (uint32_t dy = 0; dy < 2 && y * 2 + dy < h; ++dy) {
        for (uint32_t dx = 0; dx < 2 && x * 2 + dx < w; ++dx) {
          const uint8_t* p = rgba + (static_cast<size_t>(y * 2 + dy) * w + (x * 2 + dx)) * 4;
          for (int c = 0; c < 4; ++c) sum[c] += p[c];
          ++cnt;
        }
      }
      uint8_t* dst = out.data() + (static_cast<size_t>(y) * nw + x) * 4;
      for (int c = 0; c < 4; ++c) dst[c] = static_cast<uint8_t>(sum[c] / std::max<uint32_t>(1, cnt));
    }
  }
  return out;
}

}  // namespace

void ArgbPremulToRgba(const uint32_t* argb, size_t count, std::vector<uint8_t>& out_rgba) {
  out_rgba.resize(count * 4);
  for (size_t i = 0; i < count; ++i) {
    const uint32_t px = argb[i];
    const uint32_t a = (px >> 24) & 0xffu;
    const uint32_t r = (px >> 16) & 0xffu;
    const uint32_t g = (px >> 8) & 0xffu;
    const uint32_t b = px & 0xffu;
    uint8_t* dst = out_rgba.data() + i * 4;
    if (a == 0) {
      dst[0] = dst[1] = dst[2] = dst[3] = 0;
    } else if (a == 255) {
      dst[0] = static_cast<uint8_t>(r);
      dst[1] = static_cast<uint8_t>(g);
      dst[2] = static_cast<uint8_t>(b);
      dst[3] = 255;
    } else {
      auto unpremul = [&](uint32_t ch) -> uint8_t {
        return static_cast<uint8_t>(std::min<uint32_t>(255u, (ch * 255u + a / 2u) / a));
      };
      dst[0] = unpremul(r);
      dst[1] = unpremul(g);
      dst[2] = unpremul(b);
      dst[3] = static_cast<uint8_t>(a);
    }
  }
}

std::vector<uint8_t> EncodeRgbaPng(uint32_t width, uint32_t height, const uint8_t* rgba) {
  if (width == 0 || height == 0 || !rgba) return {};
  const size_t stride = static_cast<size_t>(width) * 4;
  std::vector<uint8_t> raw;
  raw.reserve((stride + 1) * height);
  for (uint32_t y = 0; y < height; ++y) {
    raw.push_back(0);  // Filter None
    const uint8_t* row = rgba + static_cast<size_t>(y) * stride;
    raw.insert(raw.end(), row, row + stride);
  }
  uLongf comp_len = compressBound(static_cast<uLong>(raw.size()));
  std::vector<uint8_t> comp(comp_len);
  if (compress2(comp.data(), &comp_len, raw.data(), static_cast<uLong>(raw.size()), Z_BEST_COMPRESSION) != Z_OK) {
    return {};
  }
  comp.resize(comp_len);

  static constexpr uint8_t kSig[8] = {0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a};
  std::vector<uint8_t> png(kSig, kSig + sizeof(kSig));
  std::vector<uint8_t> ihdr;
  AppendBE32(ihdr, width);
  AppendBE32(ihdr, height);
  ihdr.push_back(8);  // bit depth
  ihdr.push_back(6);  // RGBA
  ihdr.push_back(0);
  ihdr.push_back(0);
  ihdr.push_back(0);
  AppendChunk(png, "IHDR", ihdr.data(), ihdr.size());
  AppendChunk(png, "IDAT", comp.data(), comp.size());
  AppendChunk(png, "IEND", nullptr, 0);
  return png;
}

struct X11Cursor::Impl {
  std::mutex mu;
  MonitorInfo monitor;
  std::atomic<bool> stop{false};
  std::thread worker;
  bool started = false;

  void Run(const std::string& display_name, Callback on_state) {
    Display* dpy = XOpenDisplay(display_name.empty() ? nullptr : display_name.c_str());
    if (!dpy) return;
    int ev_base = 0, err_base = 0;
    if (!XFixesQueryExtension(dpy, &ev_base, &err_base)) {
      XCloseDisplay(dpy);
      return;
    }
    Window root = DefaultRootWindow(dpy);
    XFixesSelectCursorInput(dpy, root, XFixesDisplayCursorNotifyMask);
    XFlush(dpy);

    unsigned long last_serial = 0;
    bool have_shape = false;
    std::string cached_png_b64;
    uint32_t cached_w = 0, cached_h = 0;
    uint32_t cached_hot_x = 0, cached_hot_y = 0;

    int last_x = -99999, last_y = -99999;
    bool last_visible = false;
    bool shape_dirty = true;

    auto refresh_shape = [&]() {
      XFixesCursorImage* cur = XFixesGetCursorImage(dpy);
      if (!cur) return;
      if (cur->width > 0 && cur->height > 0 && cur->pixels) {
        const size_t n = static_cast<size_t>(cur->width) * cur->height;
        std::vector<uint32_t> argb(n);
        for (size_t i = 0; i < n; ++i) {
          argb[i] = static_cast<uint32_t>(cur->pixels[i] & 0xffffffffu);
        }
        std::vector<uint8_t> rgba;
        ArgbPremulToRgba(argb.data(), n, rgba);

        uint32_t pw = cur->width;
        uint32_t ph = cur->height;
        // Fit within hostio limits (<= 128x128 and <= 5500 PNG bytes).
        while (pw > 128 || ph > 128) {
          rgba = DownscaleHalfRgba(pw, ph, rgba.data(), pw, ph);
        }
        auto png = EncodeRgbaPng(pw, ph, rgba.data());
        while (png.size() > 5500 && pw > 16 && ph > 16) {
          rgba = DownscaleHalfRgba(pw, ph, rgba.data(), pw, ph);
          png = EncodeRgbaPng(pw, ph, rgba.data());
        }
        if (!png.empty() && png.size() <= 5500) {
          last_serial = cur->cursor_serial;
          cached_png_b64 = Base64Encode(png.data(), png.size());
          cached_w = cur->width;
          cached_h = cur->height;
          cached_hot_x = cur->xhot;
          cached_hot_y = cur->yhot;
          have_shape = true;
          shape_dirty = true;
        }
      }
      XFree(cur);
    };

    refresh_shape();

    while (!stop.load(std::memory_order_acquire)) {
      while (XPending(dpy) > 0) {
        XEvent ev{};
        XNextEvent(dpy, &ev);
        if (ev.type == ev_base + XFixesCursorNotify) {
          auto* cev = reinterpret_cast<XFixesCursorNotifyEvent*>(&ev);
          if (!have_shape || cev->cursor_serial != last_serial) {
            refresh_shape();
          }
        }
      }

      Window root_ret = None, child_ret = None;
      int root_x = 0, root_y = 0, win_x = 0, win_y = 0;
      unsigned int mask = 0;
      if (XQueryPointer(dpy, root, &root_ret, &child_ret, &root_x, &root_y, &win_x, &win_y, &mask) &&
          have_shape) {
        MonitorInfo mon;
        {
          std::lock_guard<std::mutex> lock(mu);
          mon = monitor;
        }
        if (mon.width > 0 && mon.height > 0) {
          const bool visible = root_x >= mon.x && root_x < mon.x + mon.width &&
                               root_y >= mon.y && root_y < mon.y + mon.height;
          if (shape_dirty || visible != last_visible || (visible && (root_x != last_x || root_y != last_y))) {
            const double nx = std::clamp(static_cast<double>(root_x - mon.x) / static_cast<double>(mon.width), 0.0, 1.0);
            const double ny = std::clamp(static_cast<double>(root_y - mon.y) / static_cast<double>(mon.height), 0.0, 1.0);
            const double nw = std::clamp(static_cast<double>(cached_w) / static_cast<double>(mon.width), 0.001, 0.5);
            const double nh = std::clamp(static_cast<double>(cached_h) / static_cast<double>(mon.height), 0.001, 0.5);
            const double hx = std::clamp(static_cast<double>(cached_hot_x) / std::max<double>(1.0, cached_w), 0.0, 1.0);
            const double hy = std::clamp(static_cast<double>(cached_hot_y) / std::max<double>(1.0, cached_h), 0.0, 1.0);
            JsonObject cursor{
                {"available", true},
                {"visible", visible},
                {"x", nx},
                {"y", ny},
                {"width", nw},
                {"height", nh},
                {"logicalWidth", static_cast<double>(cached_w)},
                {"logicalHeight", static_cast<double>(cached_h)},
                {"hotX", hx},
                {"hotY", hy},
                {"png", cached_png_b64},
            };
            on_state(JsonObject{{"kind", "cursor-state"}, {"cursor", std::move(cursor)}});
            last_x = root_x;
            last_y = root_y;
            last_visible = visible;
            shape_dirty = false;
          }
        }
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(16));
    }
    XCloseDisplay(dpy);
  }
};

X11Cursor::X11Cursor() : impl_(new Impl()) {}
X11Cursor::~X11Cursor() {
  Stop();
  delete impl_;
}

bool X11Cursor::Start(const std::string& display_name, MonitorInfo monitor, Callback on_state) {
  Stop();
  {
    std::lock_guard<std::mutex> lock(impl_->mu);
    impl_->monitor = std::move(monitor);
  }
  impl_->stop.store(false, std::memory_order_release);
  impl_->worker = std::thread([this, display_name, on_state = std::move(on_state)]() mutable {
    impl_->Run(display_name, std::move(on_state));
  });
  impl_->started = true;
  return true;
}

void X11Cursor::SetMonitor(const MonitorInfo& monitor) {
  std::lock_guard<std::mutex> lock(impl_->mu);
  impl_->monitor = monitor;
}

void X11Cursor::Stop() {
  if (!impl_ || !impl_->started) return;
  impl_->stop.store(true, std::memory_order_release);
  if (impl_->worker.joinable()) impl_->worker.join();
  impl_->started = false;
}

}  // namespace openremote_linux
