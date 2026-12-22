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

import Foundation

/// One serial capture queue only. Timestamps are mach_absolute_time ticks.
struct CaptureTiming {
  private var total = 0.0
  private var count = 0
  // A partial sample can be strongly biased if the system timestamp for
  // some new frames is missing or falls after their delivery callback.
  private var incomplete = false
  private var lastDisplay: UInt64 = 0
  private var lastReceived: UInt64 = 0

  static func milliseconds(display: UInt64, received: UInt64, numer: UInt32, denom: UInt32) -> Double? {
    guard display > 0, received >= display, numer > 0, denom > 0 else { return nil }
    let ms = Double(received - display) * Double(numer) / Double(denom) / 1_000_000
    return ms < 2_000 ? ms : nil
  }

  mutating func add(display: UInt64, received: UInt64, numer: UInt32, denom: UInt32) {
    guard let ms = Self.milliseconds(display: display, received: received, numer: numer, denom: denom) else {
      incomplete = true
      return
    }
    guard display > lastDisplay else { return }
    lastDisplay = display
    lastReceived = received
    total += ms
    count += 1
  }

  mutating func takeAverage(now: UInt64, numer: UInt32, denom: UInt32) -> Double? {
    defer { total = 0; count = 0; incomplete = false }
    guard !incomplete, count > 0,
      Self.milliseconds(display: lastReceived, received: now, numer: numer, denom: denom) != nil
    else { return nil }
    return total / Double(count)
  }
}
