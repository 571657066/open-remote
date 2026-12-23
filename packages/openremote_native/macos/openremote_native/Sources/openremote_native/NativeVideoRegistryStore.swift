// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
