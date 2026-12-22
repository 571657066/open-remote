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

import AppKit
import ApplicationServices
import CoreGraphics
import Darwin.membership
import Foundation

/// Operates only on the current logged-in console session. The login window
/// owns authentication. No credential is written to disk on the host.
final class RemoteUnlock {
  private let active: () -> Bool
  private let release: () -> Void
  private let reply: ([String: Any]) -> Void
  private var busy = false
  private var lastAttempt = DispatchTime(uptimeNanoseconds: 0)

  init(active: @escaping () -> Bool, release: @escaping () -> Void, reply: @escaping ([String: Any]) -> Void) {
    self.active = active
    self.release = release
    self.reply = reply
  }

  private func state() -> (principal: String, locked: Bool)? {
    guard AXIsProcessTrusted(),
          let session = CGSessionCopyCurrentDictionary() as? [String: Any],
          session[kCGSessionOnConsoleKey as String] as? Bool == true,
          let uid = (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value,
          uid == getuid(), uid != 0,
          (session[kCGSessionLoginDoneKey as String] as? Bool) == true
    else { return nil }
    var account = UUID().uuid
    guard withUnsafeMutableBytes(of: &account, { mbr_uid_to_uuid(uid, $0.bindMemory(to: UInt8.self).baseAddress) }) == 0 else { return nil }
    let principal = UUID(uuid: account).uuidString
    return (principal, session["CGSSessionScreenIsLocked"] as? Bool == true)
  }

  var consoleIsLocked: Bool? { state()?.locked }

  static func wakeLoginWindow() {
    // A Shift tap can dismiss the screen saver or reveal the password field.
    for down in [true, false] {
      CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: down)?.post(tap: .cghidEventTap)
    }
  }

  func handle(_ request: [String: Any]) {
    guard active(), let id = request["id"] as? String, let action = request["action"] as? String else { return }
    func report(_ status: String, _ fields: [String: Any] = [:]) {
      guard active() else { return }
      var payload = fields
      payload["id"] = id
      payload["status"] = status
      reply(["kind": "unlock-result", "unlock": payload])
    }
    guard !busy else { return report("busy") }
    guard let current = state() else { return report("unsupported") }
    if action == "state" {
      return report(current.locked ? "locked" : "unlocked", ["platform": "macos", "principal": current.principal])
    }
    guard action == "test" || action == "unlock", request["method"] as? String == "password",
          let secret = request["secret"] as? String, !secret.isEmpty, secret.utf8.count <= 384,
          secret.rangeOfCharacter(from: .controlCharacters) == nil
    else { return report("unsupported") }
    guard request["principal"] as? String == current.principal else { return report("changed") }
    if action == "test", current.locked { return report("already-locked") }
    if action == "unlock", !current.locked { return report("already-unlocked") }
    let now = DispatchTime.now()
    guard now.uptimeNanoseconds - lastAttempt.uptimeNanoseconds >= 15_000_000_000 else {
      return report("busy")
    }

    busy = true
    lastAttempt = now
    release()
    if action == "test" { ScreenLock.lockNow() }

    let inputDeadline = now + .seconds(8)
    func finish(_ status: String) {
      busy = false
      report(status)
    }
    func checkResult(until deadline: DispatchTime) {
      guard active() else { busy = false; return }
      guard let next = state(), next.principal == current.principal else { return finish("changed") }
      if !next.locked, let front = NSWorkspace.shared.frontmostApplication,
        front.bundleIdentifier != "com.apple.loginwindow" { return finish("success") }
      guard DispatchTime.now() < deadline else { return finish("timeout") }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { checkResult(until: deadline) }
    }
    var wokeDisplay = false
    func awaitPasswordField() {
      guard active() else { busy = false; return }
      guard let next = state(), next.principal == current.principal else { return finish("changed") }
      if next.locked {
        if !wokeDisplay {
          wokeDisplay = true
          Self.wakeLoginWindow()
        }
        if focusedLoginWindow() != nil {
          guard submit(secret) else { return finish("manual") }
          return checkResult(until: .now() + .seconds(10))
        }
      }
      guard DispatchTime.now() < inputDeadline else { return finish("manual") }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200), execute: awaitPasswordField)
    }
    awaitPasswordField()
  }

  private func focusedLoginWindow() -> pid_t? {
    var front: CFTypeRef?
    guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &front) == .success,
          let front, CFGetTypeID(front) == AXUIElementGetTypeID()
    else { return nil }
    let element = unsafeBitCast(front, to: AXUIElement.self)
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success,
          NSRunningApplication(processIdentifier: pid)?.executableURL?.path ==
            "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
    else { return nil }
    var focused: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
          let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
    else { return nil }
    let field = unsafeBitCast(focused, to: AXUIElement.self)
    var role: CFTypeRef?
    var subrole: CFTypeRef?
    let focusedSecurely = AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role) == .success &&
      role as? String == kAXTextFieldRole &&
      AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) == .success &&
      subrole as? String == kAXSecureTextFieldSubrole
    return focusedSecurely ? pid : nil
  }

  private func submit(_ secret: String) -> Bool {
    var units = Array(secret.utf16)
    defer { for i in units.indices { units[i] = 0 } }
    guard let textDown = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
          let textUp = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false),
          let enterDown = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true),
          let enterUp = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: false)
    else { return false }
    units.withUnsafeBufferPointer { chars in
      for event in [textDown, textUp] {
        event.flags = []
        event.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars.baseAddress)
      }
    }
    guard state()?.locked == true, let pid = focusedLoginWindow(), active() else { return false }
    for event in [textDown, textUp, enterDown, enterUp] { event.postToPid(pid) }
    return true
  }
}
