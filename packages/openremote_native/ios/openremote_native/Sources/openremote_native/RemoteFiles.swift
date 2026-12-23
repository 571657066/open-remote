// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Foundation
import OpenRemoteViewerCore

private let fileCallbacks = FileCallbacks()

private final class FileCallbacks {
  private let lock = NSLock()
  private var next: UInt = 0
  private var handlers: [UInt: (UInt8, Data?) -> Void] = [:]

  func add(_ handler: @escaping (UInt8, Data?) -> Void) -> UInt {
    lock.lock()
    defer { lock.unlock() }
    next += 1
    handlers[next] = handler
    return next
  }

  func remove(_ id: UInt) {
    lock.lock()
    handlers[id] = nil
    lock.unlock()
  }

  func deliver(_ id: UInt, kind: UInt8, body: Data?) {
    lock.lock()
    let handler = handlers[id]
    lock.unlock()
    handler?(kind, body)
  }
}

private func fileFrame(_ token: UInt, _ kind: UInt8, _ data: UnsafePointer<UInt8>?, _ length: Int32) {
  let body = data.map { Data(bytes: $0, count: Int(length)) }
  fileCallbacks.deliver(token, kind: kind, body: body)
}

final class RemoteFiles {
  private enum Failure: Error { case start }
  private let queue = DispatchQueue(label: "org.openremote.files")
  private var handle: Int64 = 0
  private var token: UInt = 0
  private let event: (String?) -> Void

  init(server: String, terminal: Bool = false, event: @escaping (String?) -> Void) throws {
    self.event = event
    let mode: String
    if terminal {
      mode = "terminal"
    } else {
      let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("Transfers", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      mode = "files:\(folder.resolvingSymlinksInPath().path)"
    }
    token = fileCallbacks.add { [weak self] kind, data in
      DispatchQueue.main.async {
        guard let self, self.handle > 0 else { return }
        if kind == 0 {
          self.stop()
          self.event(nil)
        } else if kind == 3, let data, let text = String(data: data, encoding: .utf8) {
          self.event(text)
        }
      }
    }
    handle = server.withCString { origin in
      mode.withCString { root in
        openremote_viewer_start(origin, root, fileFrame, token)
      }
    }
    if handle <= 0 {
      fileCallbacks.remove(token)
      throw Failure.start
    }
  }

  func send(_ text: String) {
    let active = handle
    guard active > 0, let data = text.data(using: .utf8) else { return }
    queue.async { [weak self] in
      let queued = data.withUnsafeBytes { raw -> Bool in
        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
        return openremote_viewer_send(active, base, Int32(data.count)) != 0
      }
      if !queued {
        DispatchQueue.main.async {
          guard let self, self.handle == active else { return }
          self.stop()
          self.event(nil)
        }
      }
    }
  }

  func stop() {
    let active = handle
    guard active > 0 else { return }
    handle = 0
    fileCallbacks.remove(token)
    queue.async { openremote_viewer_stop(active) }
  }

  deinit { stop() }
}
