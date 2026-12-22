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

#pragma once

#include "direct_encoder.h"

#include <cstdio>
#include <memory>

namespace openremote_native::media_internal {

// Direct NVIDIA NVENC SDK H.264 / H.265 encoder taking D3D11 NV12 textures
// with zero CPU copy. Dynamically loads nvEncodeAPI64.dll at runtime.
class NvencEncoder final : public DirectEncoder {
 public:
  // Returns nullptr when the adapter is not NVIDIA, nvEncodeAPI64.dll is
  // absent/incompatible, or the driver rejects the low-latency configuration.
  static std::unique_ptr<NvencEncoder> Open(ID3D11Device* device, int width, int height, int fps, int bitrate,
                                            bool hevc, FILE* log = nullptr);
  ~NvencEncoder() override;

  bool Encode(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr, const Output& output) override;
  bool SetBitrate(int bitrate) override;
  bool InvalidateRefFrames(uint64_t timestamp) override;

 private:
  struct Impl;
  explicit NvencEncoder(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
};

}  // namespace openremote_native::media_internal
