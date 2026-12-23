// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
