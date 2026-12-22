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

struct SourceFrameStamp {
  let timeUs: Int64
  let source: String // s: WindowServer display; c: capture callback only
}

/// A complete source timestamp requires a continuous second of valid frames.
/// Otherwise a clearly incomplete sample starts at the capture callback.
struct SourceFrameSampler {
  private var lastSeen: UInt64 = 0
  private var healthySince: UInt64 = 0
  private var lastSample: UInt64 = 0
  private var lastWallUs: Int64 = 0
  private var lastReceived: UInt64 = 0

  mutating func reset() { self = SourceFrameSampler() }

  mutating func sample(display: UInt64, received: UInt64, afterWall: UInt64,
                       numer: UInt32, denom: UInt32, wallUs: Int64) -> SourceFrameStamp? {
    func interval(_ start: UInt64, _ end: UInt64) -> Double? {
      guard start > 0, end >= start, numer > 0, denom > 0 else { return nil }
      return Double(end - start) * Double(numer) / Double(denom) / 1_000_000
    }
    defer { lastWallUs = wallUs; lastReceived = received }
    guard wallUs > 0, display > 0,
      let wallRead = interval(received, afterWall), wallRead <= 1 else {
      healthySince = 0
      return nil
    }
    let previous = lastSeen
    if display < previous {
      healthySince = 0
      lastSeen = display
      return nil
    }
    guard display > previous else { return nil }
    lastSeen = display
    let age = interval(display, received).flatMap { $0 < 2000 ? $0 : nil }
    if age == nil { healthySince = 0 }
    else if healthySince == 0 { healthySince = received }
    // The first pair establishes a wall/monotonic baseline.
    guard lastReceived > 0 else { return nil }
    if lastReceived > 0 {
      guard let monotonicMs = interval(lastReceived, received),
        abs(Double(wallUs - lastWallUs) / 1000 - monotonicMs) <= 2 else {
        healthySince = 0
        return nil
      }
    }
    guard lastSample == 0 || (interval(lastSample, received) ?? 0) >= 250 else { return nil }
    lastSample = received
    if let age, let healthyMs = interval(healthySince, received), healthyMs >= 1000,
      Double(wallUs) > age * 1000 {
      return SourceFrameStamp(timeUs: Int64(Double(wallUs) - age * 1000), source: "s")
    }
    return SourceFrameStamp(timeUs: wallUs, source: "c")
  }
}

/// A sampled access unit carries a small, skippable user-data SEI. Only the
/// viewer helper may turn H (host clock) into L (local clock); an old helper
/// leaves H in place, and the renderer therefore cannot mistake it for local.
struct FrameLatencyAnchor {
  let at: UInt64
  let ageUs: Int64
  let localStampUs: Int64
  let errorUs: UInt32
  let source: String

  static func marker(_ frame: Data, hevc: Bool, source: SourceFrameStamp?) -> Data {
    guard let source, source.timeUs > 0, ["s", "c"].contains(source.source) else { return frame }
    let body = String(format: "H%@%016llx%08x", source.source, UInt64(source.timeUs), 0)
    let prefix: [UInt8] = hevc ? [0, 0, 0, 1, 0x4e, 1, 5, 42] : [0, 0, 0, 1, 6, 5, 42]
    var result = Data(prefix)
    result.append(contentsOf: "OpenRemoteTimeV1".utf8)
    result.append(contentsOf: body.utf8)
    result.append(0x80)
    result.append(frame)
    return result
  }

  /// Convert the local wall-clock origin to a monotonic age immediately, so
  /// a later wall-clock adjustment cannot change the renderer's measurement.
  static func read(_ frame: Data, wallUs: Int64, now: UInt64) -> FrameLatencyAnchor? {
    let uuid = Array("OpenRemoteTimeV1".utf8)
    for header: [UInt8] in [[0, 0, 0, 1, 6, 5, 42], [0, 0, 0, 1, 0x4e, 1, 5, 42]] {
      let prefix = Data(header + uuid)
      guard let range = frame.prefix(4096).range(of: prefix) else { continue }
      let start = range.upperBound
      guard frame.distance(from: start, to: frame.endIndex) >= 27 else { continue }
      let body = frame[start..<frame.index(start, offsetBy: 26)]
      guard frame[frame.index(start, offsetBy: 26)] == 0x80,
        let text = String(data: body, encoding: .ascii), text.count == 26,
        text.first == "L" else { continue }
      let chars = Array(text)
      let source = String(chars[1])
      guard ["s", "d", "c"].contains(source),
        let value = Int64(String(chars[2..<18]), radix: 16),
        let error = UInt32(String(chars[18..<26]), radix: 16) else { continue }
      let age = wallUs - value
      guard age >= 0, age <= 10_000_000 else { continue }
      return FrameLatencyAnchor(at: now, ageUs: age, localStampUs: value, errorUs: error, source: source)
    }
    return nil
  }

  func milliseconds(now: UInt64) -> Double? {
    guard now >= at else { return nil }
    let ms = Double(ageUs) / 1000 + Double(now - at) / 1_000_000
    return ms < 10_000 ? ms : nil
  }
}
