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

/// Per-second timing of the host pipeline, only when OPENREMOTE_TRACE names a
/// directory (written to host.log there).
final class RemoteTrace {
  static let shared = RemoteTrace()

  private let lock = NSLock()
  private var handle: FileHandle?
  private var samples: [String: [Double]] = [:]
  private var window = Date()

  private init() {
    guard let dir = ProcessInfo.processInfo.environment["OPENREMOTE_TRACE"], !dir.isEmpty else { return }
    let path = (dir as NSString).appendingPathComponent("host.log")
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    handle = FileHandle(forWritingAtPath: path)
    handle?.seekToEndOfFile()
  }

  var enabled: Bool { handle != nil }

  /// Records [ms] under [name]; once a second writes count/avg/p90/max per name.
  func add(_ name: String, _ ms: Double) {
    guard let handle else { return }
    lock.lock()
    defer { lock.unlock() }
    samples[name, default: []].append(ms)
    let now = Date()
    guard now.timeIntervalSince(window) >= 1 else { return }
    window = now
    var line = String(format: "%.3f", now.timeIntervalSince1970)
    for (key, values) in samples.sorted(by: { $0.key < $1.key }) {
      let sorted = values.sorted()
      let avg = values.reduce(0, +) / Double(values.count)
      line += String(
        format: " %@ n%d avg%.1f p90 %.1f max%.1f", key, values.count, avg,
        sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))], sorted.last ?? 0)
    }
    samples.removeAll()
    handle.write((line + "\n").data(using: .utf8)!)
  }

  private static let msPerMachTick: Double = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return Double(info.numer) / Double(max(info.denom, 1)) / 1e6
  }()

  /// Milliseconds since a mach_absolute_time stamp.
  static func since(machTime: UInt64) -> Double {
    let now = mach_absolute_time()
    guard now >= machTime else { return 0 }
    return Double(now - machTime) * msPerMachTick
  }
}
