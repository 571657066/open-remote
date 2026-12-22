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

#ifndef OPENREMOTE_NATIVE_DECODED_PICTURE_H_
#define OPENREMOTE_NATIVE_DECODED_PICTURE_H_

#include <d3d11.h>
#include <mfidl.h>
#include <wrl/client.h>

#include <chrono>
#include <cstdint>
#include <optional>

#include "frame_timing.h"

namespace openremote_native {

// One decoded picture on the decoder's D3D11 device, SDR or HDR.
struct DecodedPicture {
  // Keeps the decoded surface reserved in the decoder's pool. Null when the
  // picture was uploaded from memory.
  Microsoft::WRL::ComPtr<IMFSample> sample;
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;  // NV12, AYUV or (HDR) P010.
  unsigned slice = 0;
  int left = 0, top = 0, width = 0, height = 0;
  bool bt709 = true, full_range = false;
  bool hdr = false;  // BT.2020 PQ
  std::optional<FrameLatencyAnchor> timing;
  // Filled in by PictureOutput::Submit.
  uint32_t serial = 0, track = 0;
  std::chrono::steady_clock::time_point decoded_at{};
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_DECODED_PICTURE_H_
