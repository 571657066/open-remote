// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import CoreGraphics

/// The largest side follows the viewport; round the other side at that aspect.
enum VideoPixelAlignment {
  static func rect(_ rect: CGRect) -> CGRect {
    guard rect.width >= 0.5, rect.height >= 0.5 else { return .zero }
    let aspect = rect.width / rect.height
    let width = (aspect >= 1 ? rect.width : rect.height.rounded() * aspect).rounded()
    let height = (aspect >= 1 ? width / aspect : rect.height).rounded()
    return CGRect(x: (rect.midX - width / 2).rounded(), y: (rect.midY - height / 2).rounded(),
                  width: width, height: height)
  }
}
