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

#include <cstddef>
#include <cstdint>
#include <functional>

#include <d3d11.h>

namespace openremote_native::media_internal {

// An H.264 or H.265 encoder on the graphics vendor's own interface rather than its
// Media Foundation transform. One call takes one picture and returns it
// encoded.
class DirectEncoder {
 public:
  using Output = std::function<void(const uint8_t*, size_t)>;

  virtual ~DirectEncoder() = default;
  // Finishes with the input texture before returning, so the caller can reuse
  // it. The texture stays on the GPU. After false, use another encoder.
  virtual bool Encode(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr, const Output& output) = 0;
  // Applies to the running encoder, without a keyframe.
  virtual bool SetBitrate(int bitrate) = 0;
  // Optional error-resilience hook: invalidates a lost reference frame by its
  // input timestamp (NVENC SDK). Backends that do not support it return false.
  virtual bool InvalidateRefFrames(uint64_t /*timestamp*/) { return false; }
};

}  // namespace openremote_native::media_internal
