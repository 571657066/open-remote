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

/// Pure-Swift token-indexed stream registry backing `NativeVideoRegistry`.
/// Validates tokens by `(sessionID, kind, slot, epoch)` so stale child views
/// from an old epoch or closed session can never address a live stream.
struct StreamRegistryToken: Equatable, Hashable {
  let sessionID: String
  let kind: String
  let slot: Int
  let epoch: UInt32

  var rawValue: String { "\(sessionID):\(kind):\(slot):\(epoch)" }

  init(sessionID: String, kind: String, slot: Int, epoch: UInt32) {
    self.sessionID = sessionID
    self.kind = kind
    self.slot = slot
    self.epoch = epoch
  }

  init?(rawValue: String) {
    let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 4,
          !parts[0].isEmpty,
          (parts[1] == "display" || parts[1] == "window"),
          let slot = Int(parts[2]), slot >= 0,
          let epoch = UInt32(parts[3])
    else { return nil }
    self.sessionID = String(parts[0])
    self.kind = String(parts[1])
    self.slot = slot
    self.epoch = epoch
  }
}

final class StreamRegistryStore<Entry> {
  private let lock = NSLock()
  private var entries: [String: (token: StreamRegistryToken, entry: Entry)] = [:]

  @discardableResult
  func register(_ token: StreamRegistryToken, entry: Entry) -> String {
    let key = token.rawValue
    lock.lock()
    // Drop any previous epoch for the same (sessionID, kind, slot).
    for (existingKey, existing) in entries
    where existing.token.sessionID == token.sessionID
      && existing.token.kind == token.kind
      && existing.token.slot == token.slot
      && existingKey != key {
      entries.removeValue(forKey: existingKey)
    }
    entries[key] = (token: token, entry: entry)
    lock.unlock()
    return key
  }

  func entry(for rawToken: String) -> Entry? {
    guard StreamRegistryToken(rawValue: rawToken) != nil else { return nil }
    lock.lock()
    defer { lock.unlock() }
    return entries[rawToken]?.entry
  }

  func update(for rawToken: String, _ transform: (inout Entry) -> Void) -> Bool {
    guard StreamRegistryToken(rawValue: rawToken) != nil else { return false }
    lock.lock()
    defer { lock.unlock() }
    guard var pair = entries[rawToken] else { return false }
    transform(&pair.entry)
    entries[rawToken] = pair
    return true
  }

  @discardableResult
  func unregister(_ rawToken: String) -> Entry? {
    lock.lock()
    defer { lock.unlock() }
    return entries.removeValue(forKey: rawToken)?.entry
  }

  func unregisterAll(sessionID: String, kind: String? = nil) -> [Entry] {
    lock.lock()
    var removed: [Entry] = []
    for (key, pair) in entries
    where pair.token.sessionID == sessionID && (kind == nil || pair.token.kind == kind) {
      removed.append(pair.entry)
      entries.removeValue(forKey: key)
    }
    lock.unlock()
    return removed
  }

  func allEntries(sessionID: String, kind: String? = nil) -> [(StreamRegistryToken, Entry)] {
    lock.lock()
    defer { lock.unlock() }
    return entries.values
      .filter { $0.token.sessionID == sessionID && (kind == nil || $0.token.kind == kind) }
      .map { ($0.token, $0.entry) }
  }

  var count: Int {
    lock.lock()
    defer { lock.unlock() }
    return entries.count
  }
}
