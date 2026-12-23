// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
