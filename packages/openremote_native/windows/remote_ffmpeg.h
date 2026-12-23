// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#pragma once

#include "direct_encoder.h"

#include <memory>
#include <string>

namespace openremote_native::media_internal {

// The graphics vendor's H.264 or H.265 encoder through FFmpeg: NVENC on NVIDIA, Quick
// Sync on Intel, and AMF on AMD.
// The DLLs come from scripts/build-windows-ffmpeg.sh.
class FfmpegEncoder final : public DirectEncoder {
 public:
  static bool Selected();
  // True when compiled with FFmpeg SDK headers and avutil/avcodec DLLs are present beside this binary.
  static bool Available();
  // nullptr without the FFmpeg build option, its DLLs or a supported adapter.
  static std::unique_ptr<FfmpegEncoder> Open(ID3D11Device* device, int width, int height, int fps, int bitrate,
                                             bool hevc, std::string* fail_reason = nullptr);
  ~FfmpegEncoder() override;

  // The sender looks for "AMD AMF" in the AMD one.
  const char* name() const;
  const char* backend_name() const;
  bool Encode(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr, const Output& output) override;
  bool SetBitrate(int bitrate) override;

 private:
  struct Impl;
  explicit FfmpegEncoder(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
};

}  // namespace openremote_native::media_internal
