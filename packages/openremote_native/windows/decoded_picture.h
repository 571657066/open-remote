// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
