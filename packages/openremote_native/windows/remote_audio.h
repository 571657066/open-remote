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

// Windows system sound and playback to speakers or a virtual microphone.
#ifndef OPENREMOTE_NATIVE_REMOTE_AUDIO_H_
#define OPENREMOTE_NATIVE_REMOTE_AUDIO_H_

#include <atomic>
#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace openremote_native {
bool MicrophoneConsentDenied();

bool HasVirtualMicrophone();

struct MicrophoneInputDevice {
  std::string uid;
  std::string name;
};

// Active Windows capture endpoints, sorted by display name.
std::vector<MicrophoneInputDevice> ListMicrophoneInputs();

// Captures a local WASAPI microphone (system default when [input_uid] is empty)
// and hands 20 ms 48 kHz stereo Opus packets (48 kbps) to [on_packet].
class MicrophoneCapture {
 public:
  enum class Error { kNone, kPermissionDenied, kInputUnavailable, kCaptureFailed };
  using OnPacket = std::function<void(const uint8_t* data, size_t size)>;
  using OnStarted = std::function<void(Error error)>;
  using OnError = std::function<void(Error error)>;

  static const char* ErrorCode(Error error);

  MicrophoneCapture(std::string input_uid, OnPacket on_packet, OnStarted on_started, OnError on_error);
  ~MicrophoneCapture();  // Stops and joins.
  MicrophoneCapture(const MicrophoneCapture&) = delete;
  MicrophoneCapture& operator=(const MicrophoneCapture&) = delete;

 private:
  void Run();
  std::string input_uid_;
  OnPacket on_packet_;
  OnStarted on_started_;
  OnError on_error_;
  std::atomic<bool> stop_{false};
  void* stop_event_ = nullptr;  // HANDLE
  std::thread thread_;
};

// Captures what the default playback device plays (WASAPI loopback) and
// hands 20 ms Opus packets to [send] on its own thread. Silence sends
// nothing. Still captures while the device is muted (the mute applies after
// the loopback point on Windows 10+; checked in Start).
class SystemAudioCapture {
 public:
  using Send = std::function<void(const uint8_t* data, size_t size)>;
  explicit SystemAudioCapture(Send send);
  ~SystemAudioCapture();  // Stops and joins.
  SystemAudioCapture(const SystemAudioCapture&) = delete;
  SystemAudioCapture& operator=(const SystemAudioCapture&) = delete;

  // Packets sent so far (diagnostics).
  uint64_t packets() const { return packets_; }

 private:
  void Run();
  Send send_;
  std::atomic<bool> stop_{false};
  std::atomic<uint64_t> packets_{0};
  std::thread thread_;
};

// Plays Opus on a WASAPI render thread. Feed packets from one thread.
class RemoteAudioPlayer {
 public:
  enum class MicrophoneStatus { kReady, kMissing, kDefaultOutput, kFailed };
  using OnMicrophoneStatus = std::function<void(MicrophoneStatus)>;

  RemoteAudioPlayer();
  // Opens only VB-CABLE. The render thread reports readiness or failure.
  explicit RemoteAudioPlayer(OnMicrophoneStatus microphone_status);
  ~RemoteAudioPlayer();
  RemoteAudioPlayer(const RemoteAudioPlayer&) = delete;
  RemoteAudioPlayer& operator=(const RemoteAudioPlayer&) = delete;

  void Decode(const uint8_t* data, size_t size);
  void SetMuted(bool muted) { muted_ = muted; }

 private:
  void Run();
  struct Decoder;
  std::unique_ptr<Decoder> decoder_;
  std::mutex mutex_;
  std::deque<float> pending_;  // Interleaved stereo.
  std::atomic<bool> muted_{false};
  std::atomic<bool> stop_{false};
  OnMicrophoneStatus microphone_status_;
  std::thread thread_;
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_AUDIO_H_
