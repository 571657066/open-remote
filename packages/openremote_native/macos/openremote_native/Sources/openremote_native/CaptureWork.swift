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

/// Commands that share the serial queue ScreenCaptureKit delivers pictures on.
///
/// When encoding is slower than the capture rate, that queue never empties and
/// work queued with a plain `async` may not run until the picture stops moving:
/// keyframe requests then go unanswered and one lost packet freezes the viewer.
/// The picture callback calls `run` first, so a command waits for one frame at
/// most; the queued block covers a still screen.
final class CaptureWork {
  let queue: DispatchQueue
  private let lock = NSLock()
  private var items: [() -> Void] = []

  init(_ queue: DispatchQueue) { self.queue = queue }

  func async(_ work: @escaping () -> Void) {
    lock.lock()
    items.append(work)
    lock.unlock()
    queue.async { self.run() }
  }

  /// On the queue only. Runs waiting commands in order.
  func run() {
    while true {
      lock.lock()
      let next = items.isEmpty ? nil : items.removeFirst()
      lock.unlock()
      guard let next else { return }
      next()
    }
  }
}
