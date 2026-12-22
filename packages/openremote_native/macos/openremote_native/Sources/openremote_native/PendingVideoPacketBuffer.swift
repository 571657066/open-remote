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
