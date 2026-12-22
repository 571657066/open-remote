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

// Media for remote sessions. The `open-remote` helper (Go) does the WebRTC
// transport; this side encodes the screen (host) or decodes it (viewer).
// Video crosses the pipe as H.264 or H.265 Annex B access units, audio as Opus packets.

/// Framed pipe messages shared with `open-remote agent` and `open-remote viewer`:
/// one kind byte, a big-endian UInt32 length, then the payload.
enum RemoteFrame {
  static let video: UInt8 = 1
  static let audio: UInt8 = 2
  static let command: UInt8 = 3
  static let clipboard: UInt8 = 4
  static let av1: UInt8 = 5
  static let clipboardRich: UInt8 = 6
  static let videoTimed: UInt8 = 8
  static let av1Timed: UInt8 = 9
  static let multiscreen: UInt8 = 10
  static let windowVideo: UInt8 = 11
  static let windowControl: UInt8 = 12

  static func limit(_ kind: UInt8) -> Int {
    if kind == clipboardRich { return RemoteClipboard.frameLimit }
    if kind == windowControl { return 64 * 1024 }
    return maxSize
  }

  static let maxSize = 4 * 1024 * 1024

  static func header(kind: UInt8, count: Int) -> Data {
    var header = Data([kind])
    var length = UInt32(count).bigEndian
    withUnsafeBytes(of: &length) { header.append(contentsOf: $0) }
    return header
  }

  static func readExactly(_ count: Int, from handle: FileHandle) -> Data? {
    var result = Data()
    while result.count < count {
      guard let part = try? handle.read(upToCount: count - result.count), !part.isEmpty else { return nil }
      result.append(part)
    }
    return result
  }

  /// Reads frames until the pipe closes.
  static func read(from handle: FileHandle, _ onFrame: (UInt8, Data) -> Void) {
    while let prefix = readExactly(5, from: handle) {
      let size = prefix.dropFirst().reduce(0) { ($0 << 8) | Int($1) }
      let limit = RemoteFrame.limit(prefix[prefix.startIndex])
      guard (1...limit).contains(size), let body = readExactly(size, from: handle) else { break }
      onFrame(prefix[prefix.startIndex], body)
    }
  }
}

/// Writes framed messages to a child's stdin off the main thread. At most
/// two video frames wait at a time; later ones are dropped (the encoder
/// then sends a keyframe).
final class RemoteFrameWriter {
  private let handle: FileHandle
  private let queue: DispatchQueue
  private let videoSlots = DispatchSemaphore(value: 2)
  private let auxiliarySlots = DispatchSemaphore(value: 3)
  private let audioSlots = DispatchSemaphore(value: 4)
  private var closed = false  // queue only

  init(_ handle: FileHandle, queue: DispatchQueue = DispatchQueue(label: "org.openremote.app.writer", qos: .userInteractive)) {
    self.handle = handle
    self.queue = queue
  }

  // Fence asynchronous capture callbacks without closing the shared pipe.
  // New writes (including host-clean) are ordered after the old queue.
  func successor() -> RemoteFrameWriter {
    queue.async { self.closed = true }
    return RemoteFrameWriter(handle, queue: queue)
  }

  @discardableResult func send(_ kind: UInt8, _ data: Data) -> Bool {
    let limit = RemoteFrame.limit(kind)
    guard !data.isEmpty, data.count <= limit else { return false }
    let slot: DispatchSemaphore?
    switch kind {
    case RemoteFrame.video: slot = videoSlots
    case RemoteFrame.multiscreen, RemoteFrame.windowVideo: slot = auxiliarySlots
    case RemoteFrame.audio: slot = audioSlots
    default: slot = nil
    }
    if let slot, slot.wait(timeout: .now()) != .success {
      if kind == RemoteFrame.video { RemoteTrace.shared.add("writer-drop", 1) }
      return false
    }
    let queued = mach_absolute_time()
    queue.async {
      defer { slot?.signal() }
      guard !self.closed else { return }
      do {
        try self.handle.write(contentsOf: RemoteFrame.header(kind: kind, count: data.count))
        try self.handle.write(contentsOf: data)
        if kind == RemoteFrame.video { RemoteTrace.shared.add("pipe", RemoteTrace.since(machTime: queued)) }
      } catch {
        self.closed = true
      }
    }
    return true
  }

  func sendJSON(_ value: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: value) { send(RemoteFrame.command, data) }
  }

  func sendWindowControlJSON(_ value: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: value) { send(RemoteFrame.windowControl, data) }
  }

  func close() {
    queue.async {
      self.closed = true
      try? self.handle.close()
    }
  }
}

enum RemoteMediaError: LocalizedError {
  case encoder(OSStatus), audio, noDisplay, colorUnavailable

  var errorDescription: String? {
    switch self {
    case .encoder(let code): return "VideoToolbox 编码失败（\(code)）"
    case .audio: return "无法初始化系统声音编码"
    case .colorUnavailable: return "此显示器无法提供所选色彩格式"
    case .noDisplay: return "未找到可采集的显示器"
    }
  }
}
