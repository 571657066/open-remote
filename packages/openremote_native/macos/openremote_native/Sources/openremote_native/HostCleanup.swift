// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Foundation

/// The main actor owns display restoration. Only one of normal completion
/// and the deadline can start it, even if a system callback arrives late.
@MainActor
final class HostCleanup {
  private var completion: ((Bool) -> Void)?

  func start(timeout: DispatchTimeInterval = .seconds(2),
             drain: @escaping @MainActor () async -> Void,
             restore: @escaping @MainActor (Bool) -> Void) {
    precondition(completion == nil)
    completion = restore
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
      self?.complete(timedOut: true)
    }
    Task { @MainActor [weak self] in
      await drain()
      self?.complete(timedOut: false)
    }
  }

  private func complete(timedOut: Bool) {
    let restore = completion
    completion = nil
    restore?(timedOut)
  }
}

/// ScreenCaptureKit may call back on a private queue after the deadline.
final class CaptureStopGate: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Never>?

  init(_ continuation: CheckedContinuation<Void, Never>) {
    self.continuation = continuation
  }

  func resume() {
    lock.lock()
    let once = continuation
    continuation = nil
    lock.unlock()
    once?.resume()
  }
}
