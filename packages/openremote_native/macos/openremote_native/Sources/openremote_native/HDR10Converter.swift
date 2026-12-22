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
import Metal

/// Transfer the linear HDR capture into the Main 10 encoder's IOSurface
/// without reading the desktop back to the CPU.
final class HDR10Converter {
  private let context: CIContext
  private let pool: CVPixelBufferPool
  private let bounds: CGRect
  private let linear: CGColorSpace
  private let pq: CGColorSpace

  init?(width: Int, height: Int) {
    guard let device = MTLCreateSystemDefaultDevice(),
          let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
          let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ)
    else { return nil }
    let attributes: [String: Any] = [
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as CFDictionary,
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
    var pool: CVPixelBufferPool?
    guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
          let pool
    else { return nil }
    self.pool = pool
    self.linear = linear
    self.pq = pq
    context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
    bounds = CGRect(x: 0, y: 0, width: width, height: height)
  }

  func convert(_ input: CVPixelBuffer) -> CVPixelBuffer? {
    guard CVPixelBufferGetPixelFormatType(input) == kCVPixelFormatType_64RGBAHalf,
          CVPixelBufferGetWidth(input) == Int(bounds.width), CVPixelBufferGetHeight(input) == Int(bounds.height)
    else { return nil }
    var buffer: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return nil }
    CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
    CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
    context.render(CIImage(cvPixelBuffer: input, options: [.colorSpace: linear]),
                   to: buffer, bounds: bounds, colorSpace: pq)
    return buffer
  }
}
