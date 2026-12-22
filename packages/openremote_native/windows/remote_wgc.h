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

// Windows.Graphics.Capture of a monitor (Windows 10 1903+). Works where
// DXGI desktop duplication does not, e.g. indirect (virtual) displays.
#ifndef OPENREMOTE_NATIVE_REMOTE_WGC_H_
#define OPENREMOTE_NATIVE_REMOTE_WGC_H_

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <d3d11.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include "capture_timing.h"

namespace openremote_native {

class WgcCapture {
 public:
  // Copies a BGRA surface (rows [pitch] apart, [width]x[height]) somewhere.
  using Sink = std::function<void(const uint8_t* pixels, size_t pitch, int width, int height)>;

  WgcCapture();
  ~WgcCapture();
  WgcCapture(const WgcCapture&) = delete;
  WgcCapture& operator=(const WgcCapture&) = delete;

  // Starts capturing [monitor]; false (with error()) when unavailable.
  bool Start(HMONITOR monitor, bool cursor);
  // Starts capturing a single window [hwnd]; false (with error()) when unavailable.
  bool StartWindow(HWND hwnd, bool cursor);
  // Hands the newest frame to [sink]; false when none arrived since the
  // last call. Sets [lost] when the capture ended (start again).
  bool Read(const Sink& sink, bool* lost);
  // Same, but hands over the frame's GPU texture (valid only during the
  // call) and the picture's size inside it.
  using TextureSink = std::function<void(ID3D11Texture2D* texture, int width, int height)>;
  bool ReadTexture(const TextureSink& sink, bool* lost);
  // The D3D11 device the textures live on (multithread protected).
  ID3D11Device* device() const;
  void SetCursor(bool cursor);
  const std::string& error() const { return error_; }
  // Signalled (auto-reset) when a new frame arrives; null before Start.
  HANDLE frame_event() const { return event_; }
  // Compositor timestamp of the frame being read, in QPC-based 100 ns units.
  int64_t frame_time() const { return frame_time_; }
  // Mean compositor-to-pool-read delay; null when no valid new frame.
  std::optional<double> TakeDelayAverage();

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
  std::string error_;
  HANDLE event_ = nullptr;
  void NoteDelay(int64_t relative, int64_t received);
  CaptureTiming timing_;
  int64_t qpc_frequency_ = 0;
  int64_t frame_time_ = 0;
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_WGC_H_
