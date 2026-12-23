// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import VideoToolbox

enum RemoteCodecs {
  static var canDecodeHEVC: Bool {
    VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
  }

  static func argument(hevc: Bool) -> String {
    hevc ? "h265,h264" : "h264"
  }
}
