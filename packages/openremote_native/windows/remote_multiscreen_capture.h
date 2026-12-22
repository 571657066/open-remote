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

#ifndef OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_CAPTURE_H_
#define OPENREMOTE_NATIVE_REMOTE_MULTISCREEN_CAPTURE_H_

#include <algorithm>
#include <array>
#include <atomic>
#include <vector>

#include "remote_channel_internal.h"
#include "remote_display.h"
#include "remote_json.h"
#include "remote_media.h"
#include "remote_multiscreen_policy.h"

namespace openremote_native {

// Used by the SYSTEM desk helper and by the local capture backend. Commands
// are serialized on the owning thread; each DXGI output runs on its own worker.
class MultiScreenCapture {
 public:
  using Send = std::function<bool(uint8_t, const uint8_t*, size_t)>;
  using Reply = std::function<void(const flutter::EncodableMap&)>;

  void Handle(const flutter::EncodableMap& command, const Send& send, const Reply& reply) {
    using channel_internal::V;
    using flutter::EncodableValue;
    const auto kind = json::Str(command, "kind");
    const auto epoch = static_cast<uint32_t>(json::Num(command, "epoch"));
    const int slot = static_cast<int>(json::Num(command, "slot"));
    if (kind == "multiscreen-stop") {
      for (auto& lane : lanes_) if (lane && lane->epoch == epoch) lane.reset();
      return;
    }
    if (kind == "multiscreen-cursor") {
      for (auto& lane : lanes_) if (lane) lane->cursor = json::Bool(command, "cursor");
      return;
    }
    if (slot < 1 || slot > static_cast<int>(lanes_.size())) return;
    auto& lane = lanes_[slot - 1];
    if (kind == "multiscreen-start") {
      if (!epoch || lane) return;
      const auto id = json::Str(command, "display");
      const auto screens = virtual_display::Screens();
      const auto screen = std::find_if(screens.begin(), screens.end(), [&](const auto& value) { return value.id == id; });
      if (screen == screens.end()) {
        reply({{V("kind"), V("multiscreen-worker")}, {V("epoch"), EncodableValue(int64_t{epoch})},
               {V("error"), V("Display is unavailable")}});
        return;
      }
      const int lw = static_cast<int>(json::Num(command, "limitWidth", 7680));
      const int lh = static_cast<int>(json::Num(command, "limitHeight", 4320));
      const std::string codec_req = json::Str(command, "codec");
      lane = std::make_unique<Lane>(epoch, static_cast<uint8_t>(slot), screen->device,
          lw > 0 ? std::clamp(lw, 320, 7680) : 7680,
          lh > 0 ? std::clamp(lh, 240, 7680) : 4320,
          std::clamp(static_cast<int>(json::Num(command, "fps", 60)), 1, 240),
          codec_req == "h265",
          std::clamp(static_cast<int>(json::Num(command, "bitrate")), kMinVideoBitrate, kMaxVideoBitrate),
          json::Bool(command, "cursor"), send, reply);
    } else if (lane && (epoch == lane->epoch || kind == "multiscreen-keyframe")) {
      if (kind == "multiscreen-rate") lane->bitrate = static_cast<int>(json::Num(command, "bitrate"));
      if (kind == "multiscreen-keyframe") lane->keyframe = true;
      if (kind == "multiscreen-format") {
        const int lw = static_cast<int>(json::Num(command, "limitWidth", 0));
        const int lh = static_cast<int>(json::Num(command, "limitHeight", 0));
        const int next_fps = static_cast<int>(json::Num(command, "fps", 0));
        const std::string codec_req = json::Str(command, "codec");
        bool changed = false;
        if (lw > 0 && lh > 0) {
          const int cw = std::clamp(lw, 320, 7680);
          const int ch = std::clamp(lh, 240, 7680);
          if (lane->limit_width.exchange(cw) != cw) changed = true;
          if (lane->limit_height.exchange(ch) != ch) changed = true;
        }
        if (next_fps > 0) {
          const int cf = std::clamp(next_fps, 1, 240);
          if (lane->fps.exchange(cf) != cf) changed = true;
        }
        if (codec_req == "h265" || codec_req == "h264") {
          const bool want_hevc = codec_req == "h265";
          if (lane->hevc.exchange(want_hevc) != want_hevc) changed = true;
        }
        if (changed) lane->reconfigure = true;
      }
    }
  }

 private:
  struct Lane {
    const uint32_t epoch;
    std::atomic<int> limit_width;
    std::atomic<int> limit_height;
    std::atomic<int> fps;
    std::atomic<bool> hevc;
    std::atomic<int> bitrate;
    std::atomic<bool> cursor;
    std::atomic<bool> keyframe{false};
    std::atomic<bool> reconfigure{false};
    std::atomic<bool> stop{false};
    std::thread worker;

    Lane(uint32_t generation, uint8_t slot, std::wstring display, int limit_w, int limit_h, int target_fps,
         bool want_hevc, int rate, bool show, Send send, Reply reply)
        : epoch(generation),
          limit_width(limit_w),
          limit_height(limit_h),
          fps(target_fps),
          hevc(want_hevc),
          bitrate(rate),
          cursor(show) {
      worker = std::thread([this, slot, display = std::move(display), send = std::move(send),
                            reply = std::move(reply)]() {
        using channel_internal::V;
        using flutter::EncodableValue;
        const auto send_frame = [&](const uint8_t* data, size_t size) {
          if (stop || size > channel_internal::kMaxFrame - 5) return false;
          std::vector<uint8_t> packet{slot, static_cast<uint8_t>(epoch >> 24), static_cast<uint8_t>(epoch >> 16),
                                      static_cast<uint8_t>(epoch >> 8), static_cast<uint8_t>(epoch)};
          packet.insert(packet.end(), data, data + size);
          return send(channel_internal::kVideoMultiScreen, packet.data(), packet.size());
        };
        while (!stop) {
          reconfigure = false;
          const int cur_w = limit_width.load();
          const int cur_h = limit_height.load();
          const int cur_fps = fps.load();
          const bool cur_hevc = hevc.load();
          struct Attempt {
            int w, h, fps;
            bool hevc;
          };
          std::vector<Attempt> attempts{{cur_w, cur_h, cur_fps, cur_hevc}};
          if (cur_hevc) attempts.push_back({cur_w, cur_h, cur_fps, false});
          attempts.push_back({1280, 720, (std::min)(cur_fps, 12), false});

          bool reconfigured = false;
          for (const auto& attempt : attempts) {
            if (stop) return;
            std::atomic<bool> failed{false};
            CaptureFormat format;
            format.display = display;
            format.prefer_dxgi = true;
            format.limit_width = attempt.w;
            format.limit_height = attempt.h;
            format.fps = attempt.fps;
            format.hevc = attempt.hevc;
            format.bitrate = (std::max)(kMinVideoBitrate, bitrate.load());
            MultiScreenRateUpdate rate_update(format.bitrate);
            ScreenStreamer stream(format, cursor, send_frame, [](int, int) {},
                                  [&](std::string) { failed = true; });
            std::string reported_encoder;
            std::string reported_capture;
            while (!stop && !failed && !reconfigure) {
              const int requested = bitrate;
              stream.SetVideoPaused(requested == 0);
              stream.SetShowsCursor(cursor);
              if (requested >= kMinVideoBitrate && rate_update.TrySubmit(requested)) {
                stream.SetBitrate(requested, [&](bool ok) {
                  if (!ok && !stop) failed = true;
                  rate_update.Complete();
                });
              }
              auto encoder = stream.encoder_name();
              auto capture = stream.capture_name();
              if (!encoder.empty() && (encoder != reported_encoder || capture != reported_capture)) {
                reported_encoder = std::move(encoder);
                reported_capture = std::move(capture);
                reply({{V("kind"), V("multiscreen-worker")}, {V("epoch"), EncodableValue(int64_t{epoch})},
                       {V("slot"), EncodableValue(int32_t{slot})}, {V("encoder"), EncodableValue(reported_encoder)},
                       {V("capture"), EncodableValue(reported_capture)}});
              }
              if (keyframe.exchange(false)) stream.RequestKeyframe();
              std::this_thread::sleep_for(std::chrono::milliseconds(40));
            }
            stream.Stop();
            if (reconfigure.load()) {
              reconfigured = true;
              break;
            }
          }
          if (!reconfigured) {
            if (!stop) reply({{V("kind"), V("multiscreen-worker")}, {V("epoch"), EncodableValue(int64_t{epoch})},
                              {V("error"), V("Auxiliary encoder is unavailable")}});
            return;
          }
        }
      });
    }

    ~Lane() {
      stop = true;
      worker.join();
    }
  };
  std::array<std::unique_ptr<Lane>, 3> lanes_;
};

}  // namespace openremote_native

#endif
