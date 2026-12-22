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
