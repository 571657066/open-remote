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

#include "remote_desk_link.h"

#include <chrono>
#include <cstdio>
#include <random>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

#include "remote_channel_internal.h"
#include "remote_json.h"
#include "remote_media.h"
#include "remote_pipe.h"

namespace openremote_native {

using channel_internal::kCommand;
using channel_internal::kMaxFrame;
using channel_internal::kVideo;
using channel_internal::kVideoAV1;
using channel_internal::RemoteLog;
using channel_internal::V;
using channel_internal::Wide;
using channel_internal::Utf8;
using flutter::EncodableMap;
using flutter::EncodableValue;

std::shared_ptr<DeskLink> DeskLink::Open(Video video, std::chrono::milliseconds hello_wait) {
  HANDLE service = ::CreateFileW(L"\\\\.\\pipe\\openremote-service", GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                                 OPEN_EXISTING, 0, nullptr);
  if (service == INVALID_HANDLE_VALUE) return nullptr;
  std::string id;
  {
    std::random_device random;
    char hex[9];
    for (int i = 0; i < 4; ++i) {
      std::snprintf(hex, sizeof(hex), "%08x", random());
      id += hex;
    }
  }
  const std::wstring name = L"\\\\.\\pipe\\openremote-desk-" + Wide(id);
  HANDLE pipe = ::CreateNamedPipeW(name.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE | FILE_FLAG_OVERLAPPED,
                                   PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, 1,
                                   1 << 20, 1 << 16, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    ::CloseHandle(service);
    return nullptr;
  }
  // Ask the service for a helper that connects to [name].
  const std::string request = "{\"desk\":\"\\\\\\\\.\\\\pipe\\\\openremote-desk-" + id + "\"}\n";
  DWORD wrote = 0;
  std::string reply;
  if (::WriteFile(service, request.data(), static_cast<DWORD>(request.size()), &wrote, nullptr)) {
    char buffer[256];
    DWORD got = 0;
    while (reply.find('\n') == std::string::npos && ::ReadFile(service, buffer, sizeof(buffer), &got, nullptr) &&
           got > 0) {
      reply.append(buffer, got);
    }
  }
  ::CloseHandle(service);
  auto answer = json::Parse(reply.substr(0, reply.find('\n')));
  const auto* map = answer ? std::get_if<EncodableMap>(&*answer) : nullptr;
  if (!map || json::Num(*map, "pid") <= 0) {
    RemoteLog(("desk helper refused: " + reply).c_str());
    ::CloseHandle(pipe);
    return nullptr;
  }
  // Wait (at most 5 s) for it to connect.
  OVERLAPPED ov{};
  ov.hEvent = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  bool connected = ::ConnectNamedPipe(pipe, &ov) != 0;
  if (!connected) {
    const DWORD error = ::GetLastError();
    if (error == ERROR_PIPE_CONNECTED) {
      connected = true;
    } else if (error == ERROR_IO_PENDING) {
      DWORD ignored = 0;
      connected = ::WaitForSingleObject(ov.hEvent, 5000) == WAIT_OBJECT_0 &&
                  ::GetOverlappedResult(pipe, &ov, &ignored, FALSE);
      if (!connected) {
        ::CancelIoEx(pipe, &ov);
        ::GetOverlappedResult(pipe, &ov, &ignored, TRUE);
      }
    }
  }
  ::CloseHandle(ov.hEvent);
  if (!connected) {
    ::CloseHandle(pipe);
    RemoteLog("desk helper did not connect");
    return nullptr;
  }
  auto link = std::shared_ptr<DeskLink>(new DeskLink(pipe, std::move(video)));
  std::weak_ptr<DeskLink> weak = link;
  link->reader_ = std::thread([weak, pipe] { Read(weak, pipe); });
  {
    std::unique_lock<std::mutex> lock(link->handshake_mutex_);
    link->handshake_.wait_for(lock, hello_wait, [&] { return link->hello_received_ || !link->IsOpen(); });
  }
  if (!link->IsOpen()) return nullptr;
  RemoteLog("desk helper connected");
  return link;
}

DeskLink::~DeskLink() {
  Close();
  // EOF can drop the last reference on the reader itself.
  if (reader_.joinable()) {
    if (reader_.get_id() == std::this_thread::get_id()) reader_.detach();
    else reader_.join();
  }
  ::CloseHandle(pipe_);
}

bool DeskLink::Unlock(const EncodableMap& request, Handler reply) {
  if (!supports_unlock_) return false;
  {
    std::lock_guard<std::mutex> lock(handler_mutex_);
    unlock_reply_ = std::move(reply);
  }
  Send({{V("kind"), V("unlock-request")}, {V("unlock"), EncodableValue(request)}});
  return true;
}

bool DeskLink::Send(const EncodableMap& command) {
  const std::string text = json::Stringify(EncodableValue(command));
  const size_t size = text.size();
  uint8_t header[5] = {kCommand, static_cast<uint8_t>(size >> 24), static_cast<uint8_t>(size >> 16),
                       static_cast<uint8_t>(size >> 8), static_cast<uint8_t>(size)};
  std::lock_guard<std::mutex> lock(write_);
  return !closed_ && PipeWrite(pipe_, header, 5) &&
         PipeWrite(pipe_, reinterpret_cast<const uint8_t*>(text.data()), size);
}

bool DeskLink::DrainCaptures() {
  if (!SupportsCaptureDrain()) return false;
  int request;
  {
    std::lock_guard<std::mutex> lock(drain_mutex_);
    request = ++drain_request_;
  }
  if (!Send({{V("kind"), V("capture-drain")}, {V("request"), EncodableValue(request)}})) return false;
  std::unique_lock<std::mutex> lock(drain_mutex_);
  drain_ready_.wait_for(lock, std::chrono::seconds(5), [&] { return drain_reply_ >= request || !IsOpen(); });
  return drain_reply_ >= request;
}

void DeskLink::SetHandler(Handler handler) {
  std::lock_guard<std::mutex> lock(handler_mutex_);
  handler_ = std::move(handler);
}

void DeskLink::SetDesktopHandler(std::function<void(const std::string&)> handler) {
  std::lock_guard<std::mutex> lock(handler_mutex_);
  desktop_handler_ = std::move(handler);
}

void DeskLink::SetVideoEnabled(bool enabled) {
  std::lock_guard<std::mutex> lock(video_mutex_);
  if (enabled && !switch_keyframe_.empty()) video_(switch_video_kind_, switch_keyframe_.data(), switch_keyframe_.size());
  switch_keyframe_.clear();
  hold_switch_keyframe_ = false;
  video_enabled_ = enabled;
}

void DeskLink::HoldSwitchKeyframe() {
  std::lock_guard<std::mutex> lock(video_mutex_);
  hold_switch_keyframe_ = true;
}

void DeskLink::Close() {
  std::lock_guard<std::mutex> lock(write_);
  if (closed_) return;
  closed_ = true;
  ::CancelIoEx(pipe_, nullptr);
  ::DisconnectNamedPipe(pipe_);
}

void DeskLink::Read(std::weak_ptr<DeskLink> weak, HANDLE pipe) {
  std::vector<uint8_t> body;
  uint8_t header[5];
  while (!weak.expired() && PipeRead(pipe, header, 5)) {
    const size_t size = (size_t{header[1]} << 24) | (size_t{header[2]} << 16) | (size_t{header[3]} << 8) | header[4];
    if (size == 0 || size > kMaxFrame) break;
    body.resize(size);
    if (!PipeRead(pipe, body.data(), size)) break;
    auto self = weak.lock();
    if (!self) break;
    if (header[0] == channel_internal::kVideoMultiScreen) {
      self->video_(header[0], body.data(), size);
    } else if (header[0] == kVideo || header[0] == kVideoAV1) {
      std::lock_guard<std::mutex> lock(self->video_mutex_);
      if (self->video_enabled_) {
        self->video_(header[0], body.data(), size);
      } else if (self->hold_switch_keyframe_) {
        self->switch_video_kind_ = header[0];
        self->switch_keyframe_ = body;
        self->hold_switch_keyframe_ = false;
      }
    } else if (header[0] == kCommand) {
      auto value = json::Parse(std::string_view(reinterpret_cast<const char*>(body.data()), size));
      const auto* event = value ? std::get_if<EncodableMap>(&*value) : nullptr;
      if (!event) continue;
      const auto kind = json::Str(*event, "kind");
      if (kind == "desk-capabilities" || kind == "desktop") {
        std::lock_guard<std::mutex> lock(self->handshake_mutex_);
        if (kind == "desk-capabilities") {
          self->supports_multiscreen_ = json::Bool(*event, "multiScreen");
          self->supports_window_target_ = json::Bool(*event, "windowTarget");
          self->supports_capture_drain_ = json::Bool(*event, "captureDrain");
          self->supports_color_ = json::Bool(*event, "hevcColor");
          self->supports_av1_ = json::Bool(*event, "av1");
          self->supports_bitrate_confirmation_ = json::Bool(*event, "bitrateConfirmation");
          self->supports_display_target_ = json::Bool(*event, "displayTarget");
          self->supports_display_switch_ = json::Bool(*event, "displaySwitch");
          self->supports_unlock_ = json::Bool(*event, "sessionUnlock");
        }
        self->hello_received_ = true;
        self->handshake_.notify_all();
      }
      if (kind == "capture-drained") {
        std::lock_guard<std::mutex> lock(self->drain_mutex_);
        self->drain_reply_ = (std::max)(self->drain_reply_, static_cast<int>(json::Num(*event, "request")));
        self->drain_ready_.notify_all();
        continue;
      }
      if (kind == "multiscreen-worker") {
        self->video_(header[0], body.data(), size);
        continue;
      }
      if (kind == "desk-capabilities") continue;
      if (kind == "desktop") {
        std::function<void(const std::string&)> dh;
        {
          std::lock_guard<std::mutex> lock(self->handler_mutex_);
          dh = self->desktop_handler_;
        }
        if (dh) dh(json::Str(*event, "name"));
      }
      if (kind == "desk-codecs") {
        NoteDeskHevc(json::Bool(*event, "hevc"));
        continue;
      }
      if (kind == "unlock-result") {
        Handler completion;
        {
          std::lock_guard<std::mutex> lock(self->handler_mutex_);
          completion = std::move(self->unlock_reply_);
        }
        if (completion) completion(*event);
        continue;
      }
      Handler handler;
      {
        std::lock_guard<std::mutex> lock(self->handler_mutex_);
        handler = self->handler_;
      }
      if (handler) handler(*event);
    }
  }
  if (auto self = weak.lock()) {
    {
      std::lock_guard<std::mutex> lock(self->write_);
      self->closed_ = true;
    }
    std::lock_guard<std::mutex> hello_lock(self->handshake_mutex_);
    self->handshake_.notify_all();
    std::lock_guard<std::mutex> drain_lock(self->drain_mutex_);
    self->drain_ready_.notify_all();
  }
}

DeskCapture::DeskCapture(std::shared_ptr<DeskLink> link, const CaptureFormat& format, bool cursor, int capture_id,
                         std::function<void(int, int)> started, std::function<void(std::string)> failed,
                         std::function<void(std::optional<double>, double, const char*, std::optional<double>)> stats,
                         std::function<void(std::string, std::string)> pipeline_changed)
    : link_(std::move(link)), names_(std::make_shared<Names>()), capture_id_(capture_id) {
  auto names = names_;
  link_->SetVideoEnabled(true);
  link_->SetHandler([names, started, failed, stats, pipeline_changed = std::move(pipeline_changed),
                     weak = std::weak_ptr<DeskLink>(link_),
                     target = Utf8(format.display), tagged = link_->SupportsAv1(),
                     capture_id](const EncodableMap& event) {
    const std::string kind = json::Str(event, "kind");
    if (tagged && (kind == "started" || kind == "failed") && json::Num(event, "captureId") != capture_id) return;
    if (kind == "started") {
      if (json::Str(event, "display") != target) {
        failed("The desktop helper did not confirm the requested screen");
        return;
      }
      {
        std::lock_guard<std::mutex> lock(names->mutex);
        names->capture_flow = json::Bool(event, "captureFlow");
        names->video_cadence = json::Bool(event, "videoCadence");
        names->encoder = json::Str(event, "encoder");
        names->capture = json::Str(event, "capture") + " \xC2\xB7 SYSTEM";
        names->telemetry.encoder = names->encoder;
        names->telemetry.backend = json::Str(event, "encoderBackend");
        names->telemetry.fallback = json::Bool(event, "encoderFallback");
        names->telemetry.fallback_reason = json::Str(event, "encoderFallbackReason");
        names->telemetry.gpu_name = json::Str(event, "gpuName");
        names->telemetry.gpu_driver = json::Str(event, "gpuDriverVersion");
      }
      started(static_cast<int>(json::Num(event, "width")), static_cast<int>(json::Num(event, "height")));
    } else if (kind == "display-switched" || kind == "display-switch-fallback" || kind == "failed") {
      Switched complete;
      const bool switched = kind == "display-switched";
      {
        std::lock_guard<std::mutex> lock(names->mutex);
        if (kind == "failed" || json::Str(event, "display") == names->switch_target) {
          complete = std::move(names->switch_complete);
          names->switch_target.clear();
          if (complete && switched) names->capture = json::Str(event, "capture") + " \xC2\xB7 SYSTEM";
        }
      }
      if (complete) {
        // Only the first target IDR needs to survive until the platform thread
        // has published display-applied. The helper orders it after this reply.
        if (switched) {
          if (auto link = weak.lock()) link->HoldSwitchKeyframe();
        }
        complete(switched, static_cast<int>(json::Num(event, "width")), static_cast<int>(json::Num(event, "height")));
      } else if (kind == "failed") {
        failed(json::Str(event, "error", "Desktop helper failed"));
      }
    } else if (kind == "bitrate-result" && json::Num(event, "captureId") == capture_id) {
      BitrateApplied complete;
      {
        std::lock_guard<std::mutex> lock(names->mutex);
        if (json::Num(event, "request") == names->bitrate_request) complete = std::move(names->bitrate_complete);
      }
      if (complete) complete(json::Bool(event, "applied"));
    } else if (kind == "cadence-result" && json::Num(event, "captureId") == capture_id) {
      BitrateApplied complete;
      {
        std::lock_guard<std::mutex> lock(names->mutex);
        if (json::Num(event, "request") == names->cadence_request) complete = std::move(names->cadence_complete);
      }
      if (complete) complete(json::Bool(event, "applied"));
    } else if (kind == "pipeline-changed") {
      if (json::Has(event, "captureId") && json::Num(event, "captureId") != capture_id) return;
      const std::string encoder = json::Str(event, "encoder");
      const std::string raw_capture = json::Str(event, "capture");
      const std::string capture = raw_capture.empty() ? std::string() : raw_capture + " \xC2\xB7 SYSTEM";
      {
        std::lock_guard<std::mutex> lock(names->mutex);
        if (!encoder.empty()) {
          names->encoder = encoder;
          names->telemetry.encoder = encoder;
        }
        if (!capture.empty()) names->capture = capture;
        if (const auto backend = json::Str(event, "encoderBackend"); !backend.empty()) {
          names->telemetry.backend = backend;
        }
        if (json::Has(event, "encoderFallback")) {
          names->telemetry.fallback = json::Bool(event, "encoderFallback");
        }
        if (json::Has(event, "encoderFallbackReason")) {
          names->telemetry.fallback_reason = json::Str(event, "encoderFallbackReason");
        }
        if (const auto gpu = json::Str(event, "gpuName"); !gpu.empty()) {
          names->telemetry.gpu_name = gpu;
        }
        if (const auto drv = json::Str(event, "gpuDriverVersion"); !drv.empty()) {
          names->telemetry.gpu_driver = drv;
        }
      }
      if (pipeline_changed && (!encoder.empty() || !capture.empty())) pipeline_changed(encoder, capture);
    } else if (kind == "stats") {
      if (json::Has(event, "captureId") && json::Num(event, "captureId") != capture_id) return;
      // Legacy helpers used zero for unknown and could report a different
      // capture path. Only the new, explicitly versioned value is unambiguous.
      std::optional<double> capture;
      if (json::Num(event, "captureTimingVersion") == 1 && json::Has(event, "captureMs")) {
        const auto value = json::Num(event, "captureMs", -1);
        if (value >= 0 && value < 2000) capture = value;
      }
      const auto source = json::Str(event, "captureSource");
      std::optional<double> present_fps;
      if (json::Has(event, "presentFps")) {
        const auto value = json::Num(event, "presentFps", -1);
        if (value >= 0 && value < 2000) present_fps = value;
      }
      if (json::Has(event, "encoderBackend") || json::Has(event, "gpuName")) {
        std::lock_guard<std::mutex> lock(names->mutex);
        if (const auto enc = json::Str(event, "encoder"); !enc.empty()) names->telemetry.encoder = enc;
        if (const auto backend = json::Str(event, "encoderBackend"); !backend.empty()) {
          names->telemetry.backend = backend;
        }
        if (json::Has(event, "encoderFallback")) {
          names->telemetry.fallback = json::Bool(event, "encoderFallback");
        }
        if (json::Has(event, "encoderFallbackReason")) {
          names->telemetry.fallback_reason = json::Str(event, "encoderFallbackReason");
        }
        if (const auto gpu = json::Str(event, "gpuName"); !gpu.empty()) names->telemetry.gpu_name = gpu;
        if (const auto drv = json::Str(event, "gpuDriverVersion"); !drv.empty()) names->telemetry.gpu_driver = drv;
      }
      stats(capture, json::Num(event, "encodeMs"), source.c_str(), present_fps);
    } else if (kind == "desktop") {
      RemoteLog(("input desktop: " + json::Str(event, "name")).c_str());
    }
  });
  link_->Send({{V("kind"), V("start")},
               {V("limitWidth"), EncodableValue(format.limit_width)},
               {V("limitHeight"), EncodableValue(format.limit_height)},
               {V("fps"), EncodableValue(format.fps)},
               {V("bitrate"), EncodableValue(format.bitrate)},
               {V("hevc"), EncodableValue(format.hevc)},
               {V("av1"), EncodableValue(format.av1)},
               {V("color"), EncodableValue(static_cast<int>(format.color))},
               {V("captureId"), EncodableValue(capture_id)},
               {V("display"), EncodableValue(Utf8(format.display))},
               {V("cursor"), EncodableValue(cursor)}});
}

bool DeskCapture::SwitchDisplay(const std::wstring& display, Switched complete) {
  if (!link_->SupportsDisplaySwitch()) return false;
  const auto target = Utf8(display);
  {
    std::lock_guard<std::mutex> lock(names_->mutex);
    if (names_->switch_complete) return false;
    names_->switch_target = target;
    names_->switch_complete = std::move(complete);
  }
  link_->SetVideoEnabled(false);
  link_->Send({{V("kind"), V("switch-display")}, {V("display"), EncodableValue(target)}});
  return true;
}

void DeskCapture::Stop() {
  link_->SetVideoEnabled(false);
  link_->SetHandler(nullptr);
  link_->Send({{V("kind"), V("stop")}});
  BitrateApplied bitrate, cadence;
  {
    std::lock_guard<std::mutex> lock(names_->mutex);
    bitrate = std::move(names_->bitrate_complete);
    cadence = std::move(names_->cadence_complete);
  }
  if (bitrate) bitrate(false);
  if (cadence) cadence(false);
}

void DeskCapture::RequestKeyframe() { link_->Send({{V("kind"), V("keyframe")}}); }

void DeskCapture::SetVideoPaused(bool paused) {
  link_->Send({{V("kind"), V(paused ? "video-pause" : "video-resume")}});
}

bool DeskCapture::SupportsCaptureFlow() const {
  std::lock_guard<std::mutex> lock(names_->mutex);
  return names_->capture_flow;
}

bool DeskCapture::SupportsVideoCadence() const {
  std::lock_guard<std::mutex> lock(names_->mutex);
  return names_->video_cadence;
}

void DeskCapture::SetVideoCadence(int fps, BitrateApplied complete) {
  int request;
  BitrateApplied previous;
  {
    std::lock_guard<std::mutex> lock(names_->mutex);
    request = ++names_->cadence_request;
    previous = std::exchange(names_->cadence_complete, std::move(complete));
  }
  if (previous) previous(false);
  if (!link_->Send({{V("kind"), V("video-cadence")}, {V("fps"), EncodableValue(fps)},
                    {V("request"), EncodableValue(request)}, {V("captureId"), EncodableValue(capture_id_)}})) {
    BitrateApplied failed;
    {
      std::lock_guard<std::mutex> lock(names_->mutex);
      if (request == names_->cadence_request) failed = std::move(names_->cadence_complete);
    }
    if (failed) failed(false);
  }
}

int DeskCapture::MaxBitrate() const {
  return link_->SupportsBitrateConfirmation() ? kMaxVideoBitrate : kDefaultVideoBitrate;
}

void DeskCapture::SetBitrate(int bitrate, BitrateApplied complete) {
  if (!link_->SupportsBitrateConfirmation()) {
    const bool supported = bitrate >= kMinVideoBitrate && bitrate <= MaxBitrate();
    if (supported) link_->Send({{V("kind"), V("bitrate")}, {V("bitrate"), EncodableValue(bitrate)}});
    if (complete) complete(supported);
    return;
  }
  int request;
  BitrateApplied previous;
  {
    std::lock_guard<std::mutex> lock(names_->mutex);
    request = ++names_->bitrate_request;
    previous = std::exchange(names_->bitrate_complete, std::move(complete));
  }
  if (previous) previous(false);
  link_->Send({{V("kind"), V("bitrate")}, {V("bitrate"), EncodableValue(bitrate)},
               {V("request"), EncodableValue(request)}, {V("captureId"), EncodableValue(capture_id_)}});
}

void DeskCapture::SetShowsCursor(bool show) {
  link_->Send({{V("kind"), V("cursor")}, {V("show"), EncodableValue(show)}});
}

std::string DeskCapture::encoder_name() const {
  std::lock_guard<std::mutex> lock(names_->mutex);
  return names_->encoder;
}

std::string DeskCapture::capture_name() const {
  std::lock_guard<std::mutex> lock(names_->mutex);
  return names_->capture;
}

EncoderTelemetry DeskCapture::encoder_telemetry() const {
  std::lock_guard<std::mutex> lock(names_->mutex);
  return names_->telemetry;
}

}  // namespace openremote_native
