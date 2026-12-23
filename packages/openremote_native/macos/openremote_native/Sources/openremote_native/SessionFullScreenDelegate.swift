// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
