// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

enum VirtualDisplayGeometry {
  static func backingScale(_ scale: Int, hiDPI: Bool) -> Int {
    hiDPI || scale > 100 ? 2 : 1
  }

  static func logicalSize(_ width: Int, _ height: Int, scale: Int) -> (Int, Int) {
    (width * 100 / scale, height * 100 / scale)
  }

  static func systemScale(pixels: (Int, Int), points: (Int, Int)) -> Int? {
    for factor in [1, 2] where pixels == (points.0 * factor, points.1 * factor) {
      return factor * 100
    }
    return nil
  }

  /// The first serial at or after `first` that no online display uses. Zero
  /// means "unspecified" to macOS and is never returned.
  static func freeSerial(from first: UInt32, taken: Set<UInt32>) -> UInt32 {
    var serial = max(1, first)
    while taken.contains(serial) { serial = max(1, serial &+ 1) }
    return serial
  }

  static func canRepresent(_ width: Int, _ height: Int, systemScale: Int) -> Bool {
    guard (320...16384).contains(width), (240...16384).contains(height),
      systemScale == 100 || systemScale == 200 else { return false }
    let factor = systemScale / 100
    return width % factor == 0 && height % factor == 0
  }
}
