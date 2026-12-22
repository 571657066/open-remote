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
