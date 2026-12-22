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

final class SessionFullScreenDelegate: NSObject, NSWindowDelegate {
  var confirmClose = false
  var onRequestClose: (() -> Void)?
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard confirmClose else { return true }
    if let onRequestClose {
      onRequestClose()
      return false
    }
    return true
  }

  private weak var sessionWindow: NSWindow?
  private let originalCollectionBehavior: NSWindow.CollectionBehavior
  private var fullScreen = false
  private var savedLevel: NSWindow.Level?
  private var activationObservers: [NSObjectProtocol] = []

  // A native full-screen Space can still summon the Dock. Keep the session
  // just above it, below the system menu bar and pop-up menus.
  private static let dockCoverLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)

  init(window: NSWindow) {
    sessionWindow = window
    originalCollectionBehavior = window.collectionBehavior
    super.init()
    // AppKit normally treats elevated windows as transient. Keep the session
    // in its native Space and let AppKit exit full screen while it is raised.
    window.collectionBehavior = originalCollectionBehavior
      .subtracting([.transient, .stationary, .fullScreenAuxiliary, .fullScreenNone])
      .union([.managed, .fullScreenPrimary])
    let notifications = NotificationCenter.default
    activationObservers = [
      notifications.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main) {
        [weak self] _ in self?.raiseAboveDock()
      },
      notifications.addObserver(forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main) {
        [weak self] _ in self?.restoreWindowLevel()
      },
    ]
  }

  deinit {
    activationObservers.forEach(NotificationCenter.default.removeObserver)
  }

  func stop() {
    guard !activationObservers.isEmpty else { return }
    fullScreen = false
    restoreWindowLevel()
    sessionWindow?.collectionBehavior = originalCollectionBehavior
    activationObservers.forEach(NotificationCenter.default.removeObserver)
    activationObservers.removeAll()
  }

  func window(
    _ window: NSWindow,
    willUseFullScreenPresentationOptions options: NSApplication.PresentationOptions
  ) -> NSApplication.PresentationOptions {
    // The native title bar follows the menu bar into view at the screen edge.
    options.subtracting([.autoHideMenuBar, .autoHideDock, .autoHideToolbar])
      .union([.hideMenuBar, .hideDock])
  }

  func windowDidEnterFullScreen(_ notification: Notification) {
    fullScreen = true
    raiseAboveDock()
  }

  func windowWillExitFullScreen(_ notification: Notification) {
    fullScreen = false
    restoreWindowLevel()
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    fullScreen = window.styleMask.contains(.fullScreen)
    raiseAboveDock()
  }

  func windowDidBecomeKey(_ notification: Notification) { raiseAboveDock() }
  func windowDidResignKey(_ notification: Notification) { restoreWindowLevel() }
  func windowWillClose(_ notification: Notification) { stop() }

  private func raiseAboveDock() {
    guard fullScreen, NSApp.isActive, let window = sessionWindow, window.isKeyWindow,
      window.level.rawValue < Self.dockCoverLevel.rawValue else { return }
    if savedLevel == nil { savedLevel = window.level }
    window.level = Self.dockCoverLevel
  }

  private func restoreWindowLevel() {
    guard let savedLevel else { return }
    self.savedLevel = nil
    sessionWindow?.level = savedLevel
  }
}
