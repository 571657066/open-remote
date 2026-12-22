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

#include "linux_microphone_channel.h"
#include "linux_microphone.h"

#include <atomic>
#include <cstring>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {

using openremote_linux::LinuxMicrophoneCapture;
using openremote_linux::ListLinuxMicrophoneInputs;
using openremote_linux::MicrophoneInputDevice;
using openremote_linux::kMicrophoneMaxOpusBytes;

constexpr int kMaxInflightPackets = 6;
constexpr gint64 kMaxPacketAgeUs = 100 * 1000;  // 100 ms

struct ChannelState {
  FlMethodChannel* channel = nullptr;  // non-owning; destroyed with channel
  std::shared_ptr<std::atomic<bool>> alive = std::make_shared<std::atomic<bool>>(true);
  std::map<std::string, std::unique_ptr<LinuxMicrophoneCapture>> captures;

  ~ChannelState() {
    alive->store(false, std::memory_order_release);
    captures.clear();
    channel = nullptr;
  }
};

struct IdleCallback {
  std::shared_ptr<std::atomic<bool>> alive;
  ChannelState* state;
  std::string method;
  std::string session;
  int64_t epoch;
  std::string error;
  std::vector<uint8_t> bytes;
  std::shared_ptr<std::atomic<int>> inflight;
  gint64 captured_us = 0;
};

gboolean DeliverOnMain(gpointer data) {
  std::unique_ptr<IdleCallback> cb(static_cast<IdleCallback*>(data));
  if (cb->inflight) cb->inflight->fetch_sub(1, std::memory_order_acq_rel);
  if (!cb->alive->load(std::memory_order_acquire) || !cb->state->channel) return G_SOURCE_REMOVE;
  if (cb->method == "packet" && g_get_monotonic_time() - cb->captured_us >= kMaxPacketAgeUs) {
    return G_SOURCE_REMOVE;
  }
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "session", fl_value_new_string(cb->session.c_str()));
  fl_value_set_string_take(args, "epoch", fl_value_new_int(cb->epoch));
  if (!cb->error.empty()) {
    fl_value_set_string_take(args, "error", fl_value_new_string(cb->error.c_str()));
  }
  if (!cb->bytes.empty()) {
    fl_value_set_string_take(args, "bytes", fl_value_new_uint8_list(cb->bytes.data(), cb->bytes.size()));
  }
  fl_method_channel_invoke_method(cb->state->channel, cb->method.c_str(), args, nullptr, nullptr, nullptr);
  return G_SOURCE_REMOVE;
}

void HandleMethodCall(FlMethodChannel*, FlMethodCall* call, gpointer user_data) {
  auto* state = static_cast<ChannelState*>(user_data);
  const char* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (!std::strcmp(method, "inputs")) {
    auto* task = g_task_new(
        nullptr, nullptr,
        [](GObject*, GAsyncResult* res, gpointer data) {
          auto* pending = FL_METHOD_CALL(data);
          std::unique_ptr<std::vector<MicrophoneInputDevice>> devices(
              static_cast<std::vector<MicrophoneInputDevice>*>(g_task_propagate_pointer(G_TASK(res), nullptr)));
          g_autoptr(FlValue) list = fl_value_new_list();
          if (devices) {
            for (const auto& d : *devices) {
              FlValue* item = fl_value_new_map();
              fl_value_set_string_take(item, "uid", fl_value_new_string(d.uid.c_str()));
              fl_value_set_string_take(item, "name", fl_value_new_string(d.name.c_str()));
              fl_value_append_take(list, item);
            }
          }
          fl_method_call_respond_success(pending, list, nullptr);
          g_object_unref(pending);
        },
        g_object_ref(call));
    g_task_run_in_thread(task, [](GTask* t, gpointer, gpointer, GCancellable*) {
      auto* list = new std::vector<MicrophoneInputDevice>(ListLinuxMicrophoneInputs());
      g_task_return_pointer(t, list, [](gpointer p) {
        delete static_cast<std::vector<MicrophoneInputDevice>*>(p);
      });
    });
    g_object_unref(task);
    return;
  }

  if (!std::strcmp(method, "start")) {
    const bool is_map = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
    FlValue* v_session = is_map ? fl_value_lookup_string(args, "session") : nullptr;
    FlValue* v_epoch = is_map ? fl_value_lookup_string(args, "epoch") : nullptr;
    FlValue* v_uid = is_map ? fl_value_lookup_string(args, "inputUid") : nullptr;
    if (!v_session || fl_value_get_type(v_session) != FL_VALUE_TYPE_STRING ||
        !v_epoch || fl_value_get_type(v_epoch) != FL_VALUE_TYPE_INT) {
      fl_method_call_respond_error(call, "invalid_request", nullptr, nullptr, nullptr);
      return;
    }
    const std::string session = fl_value_get_string(v_session);
    const int64_t epoch = fl_value_get_int(v_epoch);
    const std::string input_uid =
        (v_uid && fl_value_get_type(v_uid) == FL_VALUE_TYPE_STRING) ? fl_value_get_string(v_uid) : "";

    state->captures.erase(session);
    auto alive = state->alive;
    auto inflight = std::make_shared<std::atomic<int>>(0);

    auto capture = std::make_unique<LinuxMicrophoneCapture>(
        input_uid,
        [alive, state, session, epoch, inflight](const uint8_t* data, size_t size) {
          if (!data || size == 0 || size > kMicrophoneMaxOpusBytes) return;
          if (!alive->load(std::memory_order_acquire)) return;
          if (inflight->fetch_add(1, std::memory_order_acq_rel) >= kMaxInflightPackets) {
            inflight->fetch_sub(1, std::memory_order_acq_rel);
            return;
          }
          auto* cb = new IdleCallback{
              alive, state, "packet", session, epoch, {}, std::vector<uint8_t>(data, data + size),
              inflight, g_get_monotonic_time()};
          g_idle_add_full(G_PRIORITY_HIGH_IDLE, DeliverOnMain, cb, nullptr);
        },
        [alive, state, session, epoch](LinuxMicrophoneCapture::Error err) {
          if (!alive->load(std::memory_order_acquire)) return;
          if (err == LinuxMicrophoneCapture::Error::kNone) {
            auto* cb = new IdleCallback{alive, state, "started", session, epoch, {}, {}, nullptr, 0};
            g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, DeliverOnMain, cb, nullptr);
          } else {
            auto* cb = new IdleCallback{
                alive, state, "error", session, epoch, LinuxMicrophoneCapture::ErrorCode(err), {}, nullptr, 0};
            g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, DeliverOnMain, cb, nullptr);
          }
        },
        [alive, state, session, epoch](LinuxMicrophoneCapture::Error err) {
          if (!alive->load(std::memory_order_acquire)) return;
          auto* cb = new IdleCallback{
              alive, state, "error", session, epoch, LinuxMicrophoneCapture::ErrorCode(err), {}, nullptr, 0};
          g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, DeliverOnMain, cb, nullptr);
        });
    state->captures[session] = std::move(capture);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  if (!std::strcmp(method, "stop")) {
    const bool is_map = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
    FlValue* v_session = is_map ? fl_value_lookup_string(args, "session") : nullptr;
    if (v_session && fl_value_get_type(v_session) == FL_VALUE_TYPE_STRING) {
      state->captures.erase(fl_value_get_string(v_session));
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(call, nullptr);
}

}  // namespace

void AttachLinuxMicrophone(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel =
      fl_method_channel_new(messenger, "openremote_native/linux_microphone", FL_METHOD_CODEC(codec));
  auto* state = new ChannelState{channel};
  fl_method_channel_set_method_call_handler(
      channel, HandleMethodCall, state, [](gpointer p) { delete static_cast<ChannelState*>(p); });
}
