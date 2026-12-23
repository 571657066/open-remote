// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
