// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AppKit
import Carbon
import IOKit.hidsystem

/// macOS uses an auxiliary keyboard event for the physical Caps Lock press
/// and release. Its flagsChanged event describes the lock state instead.
enum CapsLockEvent {
  static let keyCode = CGKeyCode(kVK_CapsLock)
  static let type = UInt32(NX_SYSDEFINED)

  static func transition(_ event: CGEvent) -> (down: Bool, repeating: Bool)? {
    guard event.type.rawValue == type, let nativeEvent = NSEvent(cgEvent: event),
      nativeEvent.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
      (nativeEvent.data1 >> 16) & 0xffff == NX_KEYTYPE_CAPS_LOCK
    else { return nil }
    switch (nativeEvent.data1 >> 8) & 0xff {
    case Int(NX_KEYDOWN): return (true, nativeEvent.data1 & 1 != 0)
    case Int(NX_KEYUP): return (false, false)
    default: return nil
    }
  }

  static func make(down: Bool) -> CGEvent? {
    let transition = down ? NX_KEYDOWN : NX_KEYUP
    return NSEvent.otherEvent(
      with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(transition)),
      timestamp: 0, windowNumber: 0, context: nil, subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
      data1: Int(NX_KEYTYPE_CAPS_LOCK << 16 | transition << 8), data2: -1
    )?.cgEvent
  }
}
