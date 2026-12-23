// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import CoreImage
import CoreVideo
import Foundation

/// A decoded HDR picture (BT.2020 PQ).
struct RemoteColorFrame {
  let decodedHDR: CVPixelBuffer
  let width: Int
  let height: Int
  let serial: UInt32

  init(decodedHDR: CVPixelBuffer, serial: UInt32) {
    self.decodedHDR = decodedHDR
    self.serial = serial
    width = CVPixelBufferGetWidth(decodedHDR)
    height = CVPixelBufferGetHeight(decodedHDR)
  }

  func snapshotPNG() -> Data? {
    guard let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ),
          let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let image = CIImage(cvPixelBuffer: decodedHDR, options: [.colorSpace: pq])
    return CIContext(options: [.cacheIntermediates: false]).pngRepresentation(
      of: image, format: .RGBA8, colorSpace: srgb)
  }
}
