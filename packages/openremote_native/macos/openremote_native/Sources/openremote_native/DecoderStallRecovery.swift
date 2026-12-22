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
import VideoToolbox

/// Runs on the serial SDR video reader. A render gap alone can also be an
/// idle desktop, so require a continuing stream of access units.
struct DecoderStallRecovery {
  enum Reason: String {
    case decodeErrors = "consecutive-errors"
    case noImage = "no-image"
  }

  private var lastAU: UInt64?
  private var lastPublication: Int?
  private var stalledSince: UInt64 = 0
  private var lastRequest: UInt64?
  private var consecutiveErrors = 0

  mutating func observe(at now: UInt64, publication: Int, failed: Bool?) -> Reason? {
    defer {
      lastAU = now
      lastPublication = publication
    }
    if let failed {
      consecutiveErrors = failed ? min(consecutiveErrors + 1, 3) : 0
    }
    if lastAU.map({ now - $0 > 100_000_000 }) ?? true || publication != lastPublication {
      stalledSince = now
    }
    let reason: Reason
    if consecutiveErrors >= 3 {
      reason = .decodeErrors
    } else if now - stalledSince >= 500_000_000 {
      reason = .noImage
    } else {
      return nil
    }
    if let lastRequest, now - lastRequest < 1_000_000_000 { return nil }
    lastRequest = now
    consecutiveErrors = 0
    return reason
  }

  mutating func interrupt() {
    lastAU = nil
    consecutiveErrors = 0
  }
}

/// Remember the latest VT result for logging and consume at most one error per
/// AU. VT invokes the output callback before a synchronous submit returns.
final class DecoderStallDiagnostics {
  private let lock = NSLock()
  private var submit: (OSStatus, UInt32)?
  private var output: (OSStatus, UInt32, Bool)?
  private var failed: Bool?

  func submitted(_ status: OSStatus, flags: VTDecodeInfoFlags) {
    lock.lock()
    submit = (status, flags.rawValue)
    if failed == nil { output = nil }
    failed = failed == true || status != noErr
    lock.unlock()
  }

  func completed(_ status: OSStatus, flags: VTDecodeInfoFlags, hasImage: Bool) {
    lock.lock()
    output = (status, flags.rawValue, hasImage)
    failed = status != noErr
    lock.unlock()
  }

  func takeFailure() -> Bool? {
    lock.lock()
    defer { lock.unlock() }
    let result = failed
    failed = nil
    return result
  }

  func snapshot() -> String {
    lock.lock()
    defer { lock.unlock() }
    let submitted = submit.map { "\($0.0) flags=\($0.1)" } ?? "none"
    let completed = output.map { "\($0.0) flags=\($0.1) image=\($0.2)" } ?? "none"
    return "submit=\(submitted) output=\(completed)"
  }
}
