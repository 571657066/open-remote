// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
