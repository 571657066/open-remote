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
