// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
