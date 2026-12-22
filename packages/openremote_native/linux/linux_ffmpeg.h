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

// Linux H.264 / HEVC encoder via LGPL FFmpeg shared libraries (dlopen).
// Tries VAAPI -> NVENC -> libopenh264 (BSD software fallback), mirroring
// packages/openremote_native/windows/remote_ffmpeg.h.
#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace openremote_linux {

struct EncoderProbeResult {
  bool ffmpeg_loaded = false;
  std::string ffmpeg_dir;
  bool h264_vaapi = false;
  bool h264_nvenc = false;
  bool h264_openh264 = false;
  bool hevc_vaapi = false;
  std::string vaapi_device;
  std::string selected_h264;
  std::vector<std::string> codecs;
  bool h264_hardware = false;
};

class LinuxFfmpegEncoder {
 public:
  using Output = std::function<void(const uint8_t* data, size_t size, bool keyframe)>;

  static EncoderProbeResult Probe();

  // Opens an encoder converting BGRA (src_w x src_h) to output (out_w x out_h).
  // For H.264 tries VAAPI -> NVENC -> libopenh264 unless OPENREMOTE_LINUX_ENCODER
  // forces one of: vaapi, nvenc, openh264. For HEVC tries hevc_vaapi.
  static std::unique_ptr<LinuxFfmpegEncoder> Open(int src_w, int src_h, int out_w, int out_h,
                                                  int fps, int bitrate, bool hevc);

  ~LinuxFfmpegEncoder();

  const std::string& backend() const;
  const std::string& display_name() const;
  bool hardware() const;
  int width() const;
  int height() const;

  bool EncodeBGRA(const uint8_t* bgra, int stride, int64_t pts, bool force_idr, const Output& output);
  bool SetBitrate(int bitrate);

 private:
  struct Impl;
  explicit LinuxFfmpegEncoder(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
};

// Exposed for unit tests.
bool StartsWithParameterSets(const uint8_t* data, size_t size, bool hevc);
void FitAspectEven(int src_w, int src_h, int limit_w, int limit_h, int& out_w, int& out_h);

}  // namespace openremote_linux
