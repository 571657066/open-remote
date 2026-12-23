// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Foundation

/// Bounded per-slot FIFO buffer for video packets that arrive on the Go helper
/// reader thread after a state event (`window-state` / `multiscreen-state`) has
/// been dispatched asynchronously to the main thread, before the main thread
/// finishes creating the slot's decoder.
struct PendingVideoPacketBuffer {
  private let maxPacketsPerSlot: Int
  private var expectedEpochs: [Int: UInt32] = [:]
  private var queued: [Int: (epoch: UInt32, packets: [Data])] = [:]

  init(maxPacketsPerSlot: Int = 30) {
    self.maxPacketsPerSlot = max(1, maxPacketsPerSlot)
  }

  /// Updates expected epochs per slot and drops any buffered packets whose
  /// epoch is no longer active.
  mutating func expect(epochs: [Int: UInt32]) {
    expectedEpochs = epochs
    for (slot, entry) in queued where epochs[slot] != entry.epoch {
      queued.removeValue(forKey: slot)
    }
  }

  /// Updates a single expected epoch shared across [slots] (multiscreen).
  mutating func expectShared(epoch: UInt32, slots: [Int]) {
    guard epoch != 0 else {
      clear()
      return
    }
    var next: [Int: UInt32] = [:]
    for slot in slots {
      next[slot] = epoch
    }
    expect(epochs: next)
  }

  /// Buffers [packet] when [slot] is waiting for main-thread setup of [epoch].
  @discardableResult
  mutating func enqueue(slot: Int, epoch: UInt32, packet: Data) -> Bool {
    guard epoch != 0, expectedEpochs[slot] == epoch else { return false }
    if var existing = queued[slot], existing.epoch == epoch {
      guard existing.packets.count < maxPacketsPerSlot else { return false }
      existing.packets.append(packet)
      queued[slot] = existing
      return true
    }
    queued[slot] = (epoch: epoch, packets: [packet])
    return true
  }

  func hasPending(slot: Int, epoch: UInt32) -> Bool {
    guard let entry = queued[slot], entry.epoch == epoch else { return false }
    return !entry.packets.isEmpty
  }

  mutating func take(slot: Int, epoch: UInt32) -> [Data] {
    guard let entry = queued[slot], entry.epoch == epoch else { return [] }
    queued.removeValue(forKey: slot)
    return entry.packets
  }

  mutating func clear() {
    expectedEpochs.removeAll()
    queued.removeAll()
  }
}
