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
import Network
#if os(iOS)
import UIKit
#endif

// Main-queue state. Ignore the initial snapshot and coalesce changes during
// suspension, including a move back to the same interface after path loss.
struct ViewerPathState {
  private var current: Set<String>?
  private var background = false
  private var changed = false

  mutating func update(_ interfaces: Set<String>) -> String? {
    let previous = current
    current = interfaces
    guard previous != nil, previous != interfaces, !interfaces.isEmpty else { return nil }
    if background {
      changed = true
      return nil
    }
    return "network-changed"
  }

  mutating func suspend() { background = true }

  mutating func resume() -> String? {
    guard background else { return nil }
    background = false
    defer { changed = false }
    guard current?.isEmpty == false else { return nil }
    return changed ? "network-changed" : "network-resumed"
  }
}

final class ViewerNetworkMonitor {
  private let monitor = NWPathMonitor()
  private var state = ViewerPathState()
  private var observers: [NSObjectProtocol] = []
  private var notify: ((String) -> Void)?

  init(notify: @escaping (String) -> Void) {
    self.notify = notify
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      let active = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
      let names: Set<String> = path.status == .satisfied ? Set(active.map(\.name)) : []
      if let command = self.state.update(names) { self.notify?(command) }
    }
    #if os(iOS)
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                        object: nil, queue: .main) { [weak self] _ in
      self?.state.suspend()
    })
    observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                        object: nil, queue: .main) { [weak self] _ in
      guard let self, let command = self.state.resume() else { return }
      self.notify?(command)
    })
    #endif
    monitor.start(queue: .main)
  }

  func stop() {
    notify = nil
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    monitor.cancel()
  }

  deinit { stop() }
}
