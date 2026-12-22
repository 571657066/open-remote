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

#include "linux_microphone.h"

#include <dlfcn.h>
#include <opus/opus.h>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <utility>

// Minimal PulseAudio (LGPL-2.1+) C ABI loaded dynamically via dlopen("libpulse.so.0").
// Matches the stable libpulse.so.0 ABI (protocol 15-35+) without requiring libpulse-dev headers.
struct pa_mainloop;
struct pa_mainloop_api;
struct pa_context;
struct pa_operation;
struct pa_stream;
struct pa_spawn_api;

namespace openremote_linux {

namespace {

constexpr size_t kPaChannelsMax = 32;
constexpr uint32_t kPaInvalidIndex = static_cast<uint32_t>(-1);

enum PaSampleFormat : int32_t {
  kPaSampleFloat32LE = 5,
};

enum PaContextState : int32_t {
  kPaContextReady = 4,
  kPaContextFailed = 5,
  kPaContextTerminated = 6,
};

enum PaContextFlags : uint32_t {
  kPaContextNoFlags = 0x0000U,
};

enum PaStreamState : int32_t {
  kPaStreamReady = 2,
  kPaStreamFailed = 3,
  kPaStreamTerminated = 4,
};

enum PaStreamFlags : uint32_t {
  kPaStreamDontMove = 0x0200U,
  kPaStreamAdjustLatency = 0x2000U,
};

enum PaSubscriptionMask : uint32_t {
  kPaSubMaskSource = 0x0002U,
  kPaSubMaskServer = 0x0080U,
};

enum PaSubscriptionEventType : uint32_t {
  kPaSubEventSource = 0x0001U,
  kPaSubEventFacilityMask = 0x000FU,
  kPaSubEventChange = 0x0010U,
  kPaSubEventRemove = 0x0020U,
  kPaSubEventTypeMask = 0x0030U,
};

enum PaErrorCode : int32_t {
  kPaErrAccess = 1,
  kPaErrNoEntity = 5,
};

struct PaSampleSpec {
  int32_t format;
  uint32_t rate;
  uint8_t channels;
};

struct PaChannelMap {
  uint8_t channels;
  int32_t map[kPaChannelsMax];
};

struct PaCVolume {
  uint8_t channels;
  uint32_t values[kPaChannelsMax];
};

struct PaBufferAttr {
  uint32_t maxlength;
  uint32_t tlength;
  uint32_t prebuf;
  uint32_t minreq;
  uint32_t fragsize;
};

struct PaSourceInfo {
  const char* name;
  uint32_t index;
  const char* description;
  PaSampleSpec sample_spec;
  PaChannelMap channel_map;
  uint32_t owner_module;
  PaCVolume volume;
  int mute;
  uint32_t monitor_of_sink;
  const char* monitor_of_sink_name;
};

struct PaServerInfo {
  const char* user_name;
  const char* host_name;
  const char* server_version;
  const char* server_name;
  PaSampleSpec sample_spec;
  const char* default_sink_name;
  const char* default_source_name;
};

using PaContextNotifyCb = void (*)(pa_context*, void*);
using PaContextSubscribeCb = void (*)(pa_context*, uint32_t, uint32_t, void*);
using PaContextSuccessCb = void (*)(pa_context*, int, void*);
using PaSourceInfoCb = void (*)(pa_context*, const PaSourceInfo*, int, void*);
using PaServerInfoCb = void (*)(pa_context*, const PaServerInfo*, void*);
using PaStreamNotifyCb = void (*)(pa_stream*, void*);
using PaStreamRequestCb = void (*)(pa_stream*, size_t, void*);

struct PulseApi {
  void* lib = nullptr;
  pa_mainloop* (*mainloop_new)() = nullptr;
  void (*mainloop_free)(pa_mainloop*) = nullptr;
  pa_mainloop_api* (*mainloop_get_api)(pa_mainloop*) = nullptr;
  int (*mainloop_prepare)(pa_mainloop*, int) = nullptr;
  int (*mainloop_poll)(pa_mainloop*) = nullptr;
  int (*mainloop_dispatch)(pa_mainloop*) = nullptr;
  void (*mainloop_wakeup)(pa_mainloop*) = nullptr;

  pa_context* (*context_new)(pa_mainloop_api*, const char*) = nullptr;
  void (*context_unref)(pa_context*) = nullptr;
  int (*context_connect)(pa_context*, const char*, uint32_t, const pa_spawn_api*) = nullptr;
  void (*context_disconnect)(pa_context*) = nullptr;
  int32_t (*context_get_state)(const pa_context*) = nullptr;
  int (*context_errno)(const pa_context*) = nullptr;
  void (*context_set_state_callback)(pa_context*, PaContextNotifyCb, void*) = nullptr;
  void (*context_set_subscribe_callback)(pa_context*, PaContextSubscribeCb, void*) = nullptr;
  pa_operation* (*context_subscribe)(pa_context*, uint32_t, PaContextSuccessCb, void*) = nullptr;
  pa_operation* (*context_get_source_info_list)(pa_context*, PaSourceInfoCb, void*) = nullptr;
  pa_operation* (*context_get_source_info_by_name)(pa_context*, const char*, PaSourceInfoCb, void*) = nullptr;
  pa_operation* (*context_get_source_info_by_index)(pa_context*, uint32_t, PaSourceInfoCb, void*) = nullptr;
  pa_operation* (*context_get_server_info)(pa_context*, PaServerInfoCb, void*) = nullptr;
  void (*operation_unref)(pa_operation*) = nullptr;

  pa_stream* (*stream_new)(pa_context*, const char*, const PaSampleSpec*, const PaChannelMap*) = nullptr;
  void (*stream_unref)(pa_stream*) = nullptr;
  int (*stream_connect_record)(pa_stream*, const char*, const PaBufferAttr*, uint32_t) = nullptr;
  int (*stream_disconnect)(pa_stream*) = nullptr;
  int32_t (*stream_get_state)(const pa_stream*) = nullptr;
  uint32_t (*stream_get_device_index)(const pa_stream*) = nullptr;
  void (*stream_set_state_callback)(pa_stream*, PaStreamNotifyCb, void*) = nullptr;
  void (*stream_set_moved_callback)(pa_stream*, PaStreamNotifyCb, void*) = nullptr;
  void (*stream_set_read_callback)(pa_stream*, PaStreamRequestCb, void*) = nullptr;
  size_t (*stream_readable_size)(const pa_stream*) = nullptr;
  int (*stream_peek)(pa_stream*, const void**, size_t*) = nullptr;
  int (*stream_drop)(pa_stream*) = nullptr;

  bool Load() {
    for (const char* name : {"libpulse.so.0", "libpulse.so"}) {
      lib = ::dlopen(name, RTLD_NOW | RTLD_LOCAL);
      if (lib) break;
    }
    if (!lib) return false;
    auto sym = [this](auto& fn, const char* name) {
      fn = reinterpret_cast<std::remove_reference_t<decltype(fn)>>(::dlsym(lib, name));
      return fn != nullptr;
    };
    const bool ok =
        sym(mainloop_new, "pa_mainloop_new") &&
        sym(mainloop_free, "pa_mainloop_free") &&
        sym(mainloop_get_api, "pa_mainloop_get_api") &&
        sym(mainloop_prepare, "pa_mainloop_prepare") &&
        sym(mainloop_poll, "pa_mainloop_poll") &&
        sym(mainloop_dispatch, "pa_mainloop_dispatch") &&
        sym(mainloop_wakeup, "pa_mainloop_wakeup") &&
        sym(context_new, "pa_context_new") &&
        sym(context_unref, "pa_context_unref") &&
        sym(context_connect, "pa_context_connect") &&
        sym(context_disconnect, "pa_context_disconnect") &&
        sym(context_get_state, "pa_context_get_state") &&
        sym(context_errno, "pa_context_errno") &&
        sym(context_set_state_callback, "pa_context_set_state_callback") &&
        sym(context_set_subscribe_callback, "pa_context_set_subscribe_callback") &&
        sym(context_subscribe, "pa_context_subscribe") &&
        sym(context_get_source_info_list, "pa_context_get_source_info_list") &&
        sym(context_get_source_info_by_name, "pa_context_get_source_info_by_name") &&
        sym(context_get_source_info_by_index, "pa_context_get_source_info_by_index") &&
        sym(context_get_server_info, "pa_context_get_server_info") &&
        sym(operation_unref, "pa_operation_unref") &&
        sym(stream_new, "pa_stream_new") &&
        sym(stream_unref, "pa_stream_unref") &&
        sym(stream_connect_record, "pa_stream_connect_record") &&
        sym(stream_disconnect, "pa_stream_disconnect") &&
        sym(stream_get_state, "pa_stream_get_state") &&
        sym(stream_get_device_index, "pa_stream_get_device_index") &&
        sym(stream_set_state_callback, "pa_stream_set_state_callback") &&
        sym(stream_set_moved_callback, "pa_stream_set_moved_callback") &&
        sym(stream_set_read_callback, "pa_stream_set_read_callback") &&
        sym(stream_readable_size, "pa_stream_readable_size") &&
        sym(stream_peek, "pa_stream_peek") &&
        sym(stream_drop, "pa_stream_drop");
    if (!ok) {
      ::dlclose(lib);
      lib = nullptr;
    }
    return ok;
  }

  static const PulseApi* Get() {
    static PulseApi api;
    static const bool loaded = api.Load();
    return loaded ? &api : nullptr;
  }
};

bool CaseInsensitiveLess(const std::string& a, const std::string& b) {
  const size_t n = std::min(a.size(), b.size());
  for (size_t i = 0; i < n; ++i) {
    const unsigned char ca = static_cast<unsigned char>(a[i]);
    const unsigned char cb = static_cast<unsigned char>(b[i]);
    const int la = std::tolower(ca);
    const int lb = std::tolower(cb);
    if (la != lb) return la < lb;
  }
  if (a.size() != b.size()) return a.size() < b.size();
  return a < b;
}

bool StepUntil(const PulseApi* pa, pa_mainloop* ml, const std::function<bool()>& done,
               std::chrono::steady_clock::time_point deadline,
               const std::atomic<bool>* stop = nullptr) {
  while (!done()) {
    if (stop && stop->load(std::memory_order_acquire)) return false;
    const auto now = std::chrono::steady_clock::now();
    if (now >= deadline) return false;
    const auto remaining_us =
        std::chrono::duration_cast<std::chrono::microseconds>(deadline - now).count();
    const int wait_us = static_cast<int>(std::min<int64_t>(remaining_us, 50000));
    if (pa->mainloop_prepare(ml, wait_us) < 0) return false;
    if (pa->mainloop_poll(ml) < 0) return false;
    if (pa->mainloop_dispatch(ml) < 0) return false;
  }
  return true;
}

struct SourceRecord {
  uint32_t index = kPaInvalidIndex;
  std::string name;
  std::string description;
  bool is_monitor = false;
  bool muted = false;
};

LinuxMicrophoneCapture::Error ErrorFromPulseErrno(int err, bool follow_default) {
  if (err == kPaErrAccess) return LinuxMicrophoneCapture::Error::kPermissionDenied;
  if (err == kPaErrNoEntity && !follow_default) {
    return LinuxMicrophoneCapture::Error::kInputUnavailable;
  }
  return LinuxMicrophoneCapture::Error::kCaptureFailed;
}

}  // namespace

std::vector<MicrophoneInputDevice> ListLinuxMicrophoneInputs() {
  std::vector<MicrophoneInputDevice> result;
  const PulseApi* pa = PulseApi::Get();
  if (!pa) return result;
  pa_mainloop* ml = pa->mainloop_new();
  if (!ml) return result;
  pa_mainloop_api* api = pa->mainloop_get_api(ml);
  pa_context* ctx = pa->context_new(api, "Open Remote");
  if (!ctx) {
    pa->mainloop_free(ml);
    return result;
  }

  struct EnumState {
    const PulseApi* pa = nullptr;
    bool ctx_done = false;
    bool ctx_ready = false;
    bool list_done = false;
    std::vector<MicrophoneInputDevice> devices;
  } state;
  state.pa = pa;

  pa->context_set_state_callback(
      ctx,
      [](pa_context* c, void* userdata) {
        auto* s = static_cast<EnumState*>(userdata);
        const auto st = s->pa->context_get_state(c);
        if (st == kPaContextReady) {
          s->ctx_ready = true;
          s->ctx_done = true;
        } else if (st == kPaContextFailed || st == kPaContextTerminated) {
          s->ctx_ready = false;
          s->ctx_done = true;
        }
      },
      &state);

  const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
  if (pa->context_connect(ctx, nullptr, kPaContextNoFlags, nullptr) >= 0 &&
      StepUntil(pa, ml, [&] { return state.ctx_done; }, deadline) && state.ctx_ready) {
    pa_operation* op = pa->context_get_source_info_list(
        ctx,
        [](pa_context*, const PaSourceInfo* info, int eol, void* userdata) {
          auto* s = static_cast<EnumState*>(userdata);
          if (eol != 0 || !info) {
            s->list_done = true;
            return;
          }
          // Skip speaker/sink monitor sources so only real/virtual microphones appear.
          if (info->monitor_of_sink != kPaInvalidIndex) return;
          if (!info->name || !info->name[0]) return;
          const std::string uid = info->name;
          const std::string name =
              (info->description && info->description[0]) ? info->description : uid;
          s->devices.push_back({uid, name});
        },
        &state);
    if (op) {
      StepUntil(pa, ml, [&] { return state.list_done || !state.ctx_ready; }, deadline);
      pa->operation_unref(op);
    }
  }

  pa->context_set_state_callback(ctx, nullptr, nullptr);
  pa->context_disconnect(ctx);
  pa->context_unref(ctx);
  pa->mainloop_free(ml);

  result = std::move(state.devices);
  std::sort(result.begin(), result.end(), [](const MicrophoneInputDevice& a, const MicrophoneInputDevice& b) {
    if (a.name != b.name) return CaseInsensitiveLess(a.name, b.name);
    return a.uid < b.uid;
  });
  return result;
}

const char* LinuxMicrophoneCapture::ErrorCode(Error error) {
  switch (error) {
    case Error::kNone: return "";
    case Error::kPermissionDenied: return "microphone-permission-denied";
    case Error::kInputUnavailable: return "microphone-input-unavailable";
    case Error::kCaptureFailed: return "microphone-capture-failed";
  }
  return "microphone-capture-failed";
}

LinuxMicrophoneCapture::LinuxMicrophoneCapture(std::string input_uid, OnPacket on_packet,
                                               OnStarted on_started, OnError on_error)
    : input_uid_(std::move(input_uid)),
      on_packet_(std::move(on_packet)),
      on_started_(std::move(on_started)),
      on_error_(std::move(on_error)) {
  thread_ = std::thread([this] { Run(); });
}

LinuxMicrophoneCapture::~LinuxMicrophoneCapture() { Stop(); }

void LinuxMicrophoneCapture::Stop() {
  stop_.store(true, std::memory_order_release);
  {
    std::lock_guard<std::mutex> lock(wake_mutex_);
    if (wake_ml_) {
      if (const PulseApi* pa = PulseApi::Get()) pa->mainloop_wakeup(wake_ml_);
    }
  }
  if (thread_.joinable()) thread_.join();
}

void LinuxMicrophoneCapture::Run() {
  const bool follow_default = input_uid_.empty();
  const auto report_start = [this](Error err) {
    if (on_started_ && !stop_.load(std::memory_order_acquire)) on_started_(err);
  };
  const auto report_error = [this](Error err) {
    if (on_error_ && !stop_.load(std::memory_order_acquire)) on_error_(err);
  };

  const PulseApi* pa = PulseApi::Get();
  if (!pa) {
    report_start(Error::kCaptureFailed);
    return;
  }

  int opus_err = 0;
  OpusEncoder* encoder =
      opus_encoder_create(kMicrophoneSampleRate, kMicrophoneChannels, OPUS_APPLICATION_AUDIO, &opus_err);
  if (!encoder || opus_err != OPUS_OK) {
    report_start(Error::kCaptureFailed);
    return;
  }
  struct EncoderGuard {
    OpusEncoder* enc;
    ~EncoderGuard() {
      if (enc) opus_encoder_destroy(enc);
    }
  } encoder_guard{encoder};
  opus_encoder_ctl(encoder, OPUS_SET_BITRATE(kMicrophoneBitrate));
  opus_encoder_ctl(encoder, OPUS_SET_DTX(0));

  pa_mainloop* ml = pa->mainloop_new();
  if (!ml) {
    report_start(Error::kCaptureFailed);
    return;
  }
  {
    std::lock_guard<std::mutex> lock(wake_mutex_);
    wake_ml_ = ml;
  }
  struct MainloopGuard {
    const PulseApi* pa;
    LinuxMicrophoneCapture* self;
    pa_mainloop* ml;
    ~MainloopGuard() {
      {
        std::lock_guard<std::mutex> lock(self->wake_mutex_);
        self->wake_ml_ = nullptr;
      }
      if (ml) pa->mainloop_free(ml);
    }
  } ml_guard{pa, this, ml};

  if (stop_.load(std::memory_order_acquire)) return;

  pa_context* ctx = pa->context_new(pa->mainloop_get_api(ml), "Open Remote");
  if (!ctx) {
    report_start(Error::kCaptureFailed);
    return;
  }

  struct CaptureState {
    const PulseApi* pa = nullptr;
    LinuxMicrophoneCapture* self = nullptr;
    OpusEncoder* encoder = nullptr;
    pa_context* ctx = nullptr;
    pa_stream* stream = nullptr;
    bool follow_default = true;
    std::string requested_uid;
    bool ctx_done = false;
    bool ctx_ready = false;
    bool stream_done = false;
    bool stream_ready = false;
    bool started_reported = false;
    bool failed = false;
    Error failure = Error::kCaptureFailed;
    uint32_t source_index = kPaInvalidIndex;
    bool muted = false;
    LinuxMicrophoneFrameAccumulator accumulator;
    std::vector<uint8_t> pending_bytes;
    std::vector<uint8_t> packet = std::vector<uint8_t>(kMicrophoneMaxOpusBytes);

    void Fail(Error err) {
      if (failed) return;
      failed = true;
      failure = err;
    }

    void RefreshSourceInfo(uint32_t idx) {
      if (!ctx || idx == kPaInvalidIndex) return;
      pa_operation* op = pa->context_get_source_info_by_index(
          ctx, idx,
          [](pa_context*, const PaSourceInfo* info, int eol, void* userdata) {
            auto* st = static_cast<CaptureState*>(userdata);
            if (eol != 0 || !info) return;
            if (info->index != st->source_index) return;
            // Never silently record a speaker monitor after the last mic disappears.
            if (info->monitor_of_sink != kPaInvalidIndex) {
              st->Fail(st->follow_default ? Error::kCaptureFailed : Error::kInputUnavailable);
              return;
            }
            if (!st->follow_default && (!info->name || st->requested_uid != info->name)) {
              st->Fail(Error::kInputUnavailable);
              return;
            }
            st->muted = info->mute != 0;
          },
          this);
      if (op) pa->operation_unref(op);
    }
  } state;

  state.pa = pa;
  state.self = this;
  state.encoder = encoder;
  state.ctx = ctx;
  state.follow_default = follow_default;
  state.requested_uid = input_uid_;

  struct PulseCleanup {
    const PulseApi* pa;
    CaptureState* st;
    ~PulseCleanup() {
      if (st->stream) {
        pa->stream_set_read_callback(st->stream, nullptr, nullptr);
        pa->stream_set_state_callback(st->stream, nullptr, nullptr);
        pa->stream_set_moved_callback(st->stream, nullptr, nullptr);
        pa->stream_disconnect(st->stream);
        pa->stream_unref(st->stream);
        st->stream = nullptr;
      }
      if (st->ctx) {
        pa->context_set_subscribe_callback(st->ctx, nullptr, nullptr);
        pa->context_set_state_callback(st->ctx, nullptr, nullptr);
        pa->context_disconnect(st->ctx);
        pa->context_unref(st->ctx);
        st->ctx = nullptr;
      }
    }
  } pulse_cleanup{pa, &state};

  pa->context_set_state_callback(
      ctx,
      [](pa_context* c, void* userdata) {
        auto* st = static_cast<CaptureState*>(userdata);
        const auto cs = st->pa->context_get_state(c);
        if (cs == kPaContextReady) {
          st->ctx_ready = true;
          st->ctx_done = true;
        } else if (cs == kPaContextFailed || cs == kPaContextTerminated) {
          st->ctx_ready = false;
          st->ctx_done = true;
          st->Fail(ErrorFromPulseErrno(st->pa->context_errno(c), st->follow_default));
        }
      },
      &state);

  const auto connect_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(3);
  if (pa->context_connect(ctx, nullptr, kPaContextNoFlags, nullptr) < 0 ||
      !StepUntil(pa, ml, [&] { return state.ctx_done; }, connect_deadline, &stop_) || !state.ctx_ready) {
    report_start(state.failed ? state.failure : Error::kCaptureFailed);
    return;
  }

  // Inspect available sources before opening the stream so missing devices or
  // monitor-only systems fail cleanly instead of capturing speaker output.
  std::string connect_device;
  const auto query_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
  if (!follow_default) {
    struct Lookup {
      bool done = false;
      bool found = false;
      SourceRecord rec;
    } lookup;
    pa_operation* op = pa->context_get_source_info_by_name(
        ctx, input_uid_.c_str(),
        [](pa_context*, const PaSourceInfo* info, int eol, void* userdata) {
          auto* l = static_cast<Lookup*>(userdata);
          if (eol != 0 || !info) {
            l->done = true;
            return;
          }
          if (info->monitor_of_sink != kPaInvalidIndex) return;
          l->found = true;
          l->rec.index = info->index;
          l->rec.name = info->name ? info->name : "";
          l->rec.muted = info->mute != 0;
        },
        &lookup);
    if (!op || !StepUntil(pa, ml, [&] { return lookup.done || state.failed; }, query_deadline, &stop_)) {
      if (op) pa->operation_unref(op);
      report_start(state.failed ? state.failure : Error::kInputUnavailable);
      return;
    }
    pa->operation_unref(op);
    if (!lookup.found) {
      report_start(Error::kInputUnavailable);
      return;
    }
    connect_device = input_uid_;
    state.source_index = lookup.rec.index;
    state.muted = lookup.rec.muted;
  } else {
    struct DefaultQuery {
      bool server_done = false;
      bool list_done = false;
      std::string default_source;
      std::vector<SourceRecord> sources;
    } q;
    pa_operation* srv = pa->context_get_server_info(
        ctx,
        [](pa_context*, const PaServerInfo* info, void* userdata) {
          auto* dq = static_cast<DefaultQuery*>(userdata);
          if (info && info->default_source_name) dq->default_source = info->default_source_name;
          dq->server_done = true;
        },
        &q);
    if (srv) {
      StepUntil(pa, ml, [&] { return q.server_done || state.failed; }, query_deadline, &stop_);
      pa->operation_unref(srv);
    }
    pa_operation* list = pa->context_get_source_info_list(
        ctx,
        [](pa_context*, const PaSourceInfo* info, int eol, void* userdata) {
          auto* dq = static_cast<DefaultQuery*>(userdata);
          if (eol != 0 || !info) {
            dq->list_done = true;
            return;
          }
          if (!info->name || !info->name[0]) return;
          dq->sources.push_back({
              info->index,
              info->name,
              (info->description && info->description[0]) ? info->description : info->name,
              info->monitor_of_sink != kPaInvalidIndex,
              info->mute != 0,
          });
        },
        &q);
    if (list) {
      StepUntil(pa, ml, [&] { return q.list_done || state.failed; }, query_deadline, &stop_);
      pa->operation_unref(list);
    }
    if (state.failed || stop_.load(std::memory_order_acquire)) {
      report_start(state.failed ? state.failure : Error::kCaptureFailed);
      return;
    }
    const SourceRecord* chosen = nullptr;
    for (const auto& s : q.sources) {
      if (!s.is_monitor && !q.default_source.empty() && s.name == q.default_source) {
        chosen = &s;
        break;
      }
    }
    if (!chosen) {
      for (const auto& s : q.sources) {
        if (!s.is_monitor) {
          chosen = &s;
          connect_device = s.name;
          break;
        }
      }
    }
    if (!chosen) {
      report_start(Error::kCaptureFailed);
      return;
    }
    state.source_index = chosen->index;
    state.muted = chosen->muted;
  }

  pa->context_set_subscribe_callback(
      ctx,
      [](pa_context*, uint32_t t, uint32_t idx, void* userdata) {
        auto* st = static_cast<CaptureState*>(userdata);
        const auto facility = t & kPaSubEventFacilityMask;
        const auto op = t & kPaSubEventTypeMask;
        if (facility != kPaSubEventSource || idx != st->source_index) return;
        if (op == kPaSubEventRemove) {
          if (!st->follow_default) st->Fail(Error::kInputUnavailable);
        } else if (op == kPaSubEventChange) {
          st->RefreshSourceInfo(idx);
        }
      },
      &state);
  if (pa_operation* sub =
          pa->context_subscribe(ctx, kPaSubMaskSource | kPaSubMaskServer, nullptr, nullptr)) {
    pa->operation_unref(sub);
  }

  PaSampleSpec ss{};
  ss.format = kPaSampleFloat32LE;
  ss.rate = kMicrophoneSampleRate;
  ss.channels = kMicrophoneChannels;

  pa_stream* stream = pa->stream_new(ctx, "Remote microphone", &ss, nullptr);
  if (!stream) {
    report_start(Error::kCaptureFailed);
    return;
  }
  state.stream = stream;

  pa->stream_set_state_callback(
      stream,
      [](pa_stream* s, void* userdata) {
        auto* st = static_cast<CaptureState*>(userdata);
        const auto ss = st->pa->stream_get_state(s);
        if (ss == kPaStreamReady) {
          st->stream_ready = true;
          st->stream_done = true;
          st->source_index = st->pa->stream_get_device_index(s);
          st->RefreshSourceInfo(st->source_index);
        } else if (ss == kPaStreamFailed || ss == kPaStreamTerminated) {
          st->stream_ready = false;
          st->stream_done = true;
          st->Fail(ErrorFromPulseErrno(st->pa->context_errno(st->ctx), st->follow_default));
        }
      },
      &state);

  pa->stream_set_moved_callback(
      stream,
      [](pa_stream* s, void* userdata) {
        auto* st = static_cast<CaptureState*>(userdata);
        st->source_index = st->pa->stream_get_device_index(s);
        if (!st->follow_default) {
          st->Fail(Error::kInputUnavailable);
          return;
        }
        st->RefreshSourceInfo(st->source_index);
      },
      &state);

  pa->stream_set_read_callback(
      stream,
      [](pa_stream* s, size_t, void* userdata) {
        auto* st = static_cast<CaptureState*>(userdata);
        if (st->self->stop_.load(std::memory_order_acquire) || st->failed) return;
        constexpr size_t kBytesPerFrame = kMicrophoneChannels * sizeof(float);
        while (st->pa->stream_readable_size(s) > 0 && !st->self->stop_.load(std::memory_order_acquire)) {
          const void* data = nullptr;
          size_t nbytes = 0;
          if (st->pa->stream_peek(s, &data, &nbytes) < 0) {
            st->Fail(ErrorFromPulseErrno(st->pa->context_errno(st->ctx), st->follow_default));
            return;
          }
          if (nbytes == 0) break;
          if (!data || st->muted) {
            st->pending_bytes.insert(st->pending_bytes.end(), nbytes, 0);
          } else {
            const auto* bytes = static_cast<const uint8_t*>(data);
            st->pending_bytes.insert(st->pending_bytes.end(), bytes, bytes + nbytes);
          }
          st->pa->stream_drop(s);
        }
        const size_t frames = st->pending_bytes.size() / kBytesPerFrame;
        if (frames == 0) return;
        const size_t consume_bytes = frames * kBytesPerFrame;
        std::vector<float> stereo(frames * kMicrophoneChannels);
        std::memcpy(stereo.data(), st->pending_bytes.data(), consume_bytes);
        st->pending_bytes.erase(st->pending_bytes.begin(),
                                st->pending_bytes.begin() + static_cast<std::ptrdiff_t>(consume_bytes));
        st->accumulator.PushStereo(stereo.data(), frames, st->muted, [&](const float* frame) {
          if (!st->started_reported) return;
          const int n = opus_encode_float(st->encoder, frame, kMicrophoneFrameSamples, st->packet.data(),
                                          static_cast<opus_int32>(st->packet.size()));
          if (n > 0 && static_cast<size_t>(n) <= kMicrophoneMaxOpusBytes && st->self->on_packet_ &&
              !st->self->stop_.load(std::memory_order_acquire)) {
            st->self->on_packet_(st->packet.data(), static_cast<size_t>(n));
          }
        });
      },
      &state);

  PaBufferAttr attr{};
  attr.maxlength = static_cast<uint32_t>(-1);
  attr.tlength = static_cast<uint32_t>(-1);
  attr.prebuf = static_cast<uint32_t>(-1);
  attr.minreq = static_cast<uint32_t>(-1);
  attr.fragsize = kMicrophoneFrameSamples * kMicrophoneChannels * sizeof(float);  // 20 ms

  uint32_t flags = kPaStreamAdjustLatency;
  if (!follow_default) flags |= kPaStreamDontMove;

  const char* device = connect_device.empty() ? nullptr : connect_device.c_str();
  const auto stream_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(3);
  if (pa->stream_connect_record(stream, device, &attr, flags) < 0 ||
      !StepUntil(pa, ml, [&] { return state.stream_done || state.failed; }, stream_deadline, &stop_) ||
      !state.stream_ready || state.failed) {
    report_start(state.failed ? state.failure : Error::kCaptureFailed);
    return;
  }

  state.started_reported = true;
  report_start(Error::kNone);

  while (!stop_.load(std::memory_order_acquire) && !state.failed) {
    if (pa->mainloop_prepare(ml, 100000) < 0) {
      state.Fail(Error::kCaptureFailed);
      break;
    }
    if (pa->mainloop_poll(ml) < 0) {
      state.Fail(Error::kCaptureFailed);
      break;
    }
    if (pa->mainloop_dispatch(ml) < 0) {
      state.Fail(Error::kCaptureFailed);
      break;
    }
  }

  if (state.failed && state.started_reported && !stop_.load(std::memory_order_acquire)) {
    report_error(state.failure);
  }
}

}  // namespace openremote_linux
