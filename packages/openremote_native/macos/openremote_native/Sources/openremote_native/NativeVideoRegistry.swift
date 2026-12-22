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
import Foundation

/// Process-global registry allowing macOS child Flutter engines (opened via
/// `desktop_multi_window`) to attach directly to the main session's decoded
/// `RemoteNativeVideo` Metal producers and route pointer/keyboard/IME input
/// straight to `RemoteViewerSession` with zero Dart cross-engine hops.
final class NativeVideoRegistry {
  static let shared = NativeVideoRegistry()

  struct Entry {
    weak var video: RemoteNativeVideo?
    weak var chrome: DetachedSessionChrome?
    weak var attachedWindow: NSWindow?
    let displayID: String?
    let windowID: UInt64
    var appName: String
    var title: String
    let sendInput: ([String: Any]) -> Void
    let reportMetrics: ((Double, Double, Double) -> Void)?
    let onUserClosed: (() -> Void)?
  }

  private let store = StreamRegistryStore<Entry>()

  private init() {}

  @discardableResult
  func register(
    sessionID: String,
    kind: String,
    slot: Int,
    epoch: UInt32,
    video: RemoteNativeVideo?,
    chrome: DetachedSessionChrome?,
    displayID: String? = nil,
    windowID: UInt64 = 0,
    appName: String = "",
    title: String = "",
    sendInput: @escaping ([String: Any]) -> Void,
    reportMetrics: ((Double, Double, Double) -> Void)? = nil,
    onUserClosed: (() -> Void)? = nil
  ) -> String {
    let token = StreamRegistryToken(sessionID: sessionID, kind: kind, slot: slot, epoch: epoch)
    return store.register(
      token,
      entry: Entry(
        video: video,
        chrome: chrome,
        attachedWindow: nil,
        displayID: displayID,
        windowID: windowID,
        appName: appName,
        title: title,
        sendInput: sendInput,
        reportMetrics: reportMetrics,
        onUserClosed: onUserClosed
      )
    )
  }

  func video(for token: String) -> RemoteNativeVideo? {
    store.entry(for: token)?.video
  }

  func chrome(for token: String) -> DetachedSessionChrome? {
    store.entry(for: token)?.chrome
  }

  @discardableResult
  func sendInput(for token: String, input: [String: Any]) -> Bool {
    guard let entry = store.entry(for: token) else { return false }
    entry.sendInput(input)
    return true
  }

  @discardableResult
  func reportMetrics(for token: String, width: Double, height: Double, scale: Double) -> Bool {
    guard let entry = store.entry(for: token), let report = entry.reportMetrics else { return false }
    report(width, height, scale)
    return true
  }

  func attachedWindow(for token: String) -> NSWindow? {
    store.entry(for: token)?.attachedWindow
  }

  func updateWindowInfo(for token: String, appName: String, title: String) {
    _ = store.update(for: token) { entry in
      entry.appName = appName
      entry.title = title
    }
  }

  func notifyUserClosed(for token: String) {
    let callback = store.entry(for: token)?.onUserClosed
    detachWindow(for: token)
    if let callback {
      DispatchQueue.main.async { callback() }
    }
  }

  func attachWindow(_ window: NSWindow, for token: String) {
    _ = store.update(for: token) { entry in
      entry.attachedWindow = window
    }
  }

  func detachWindow(for token: String) {
    _ = store.update(for: token) { entry in
      entry.attachedWindow = nil
    }
  }

  /// Checks whether the mouse pointer was dropped over the main session window's
  /// top 48px tab strip so a dragged display child window docks cleanly back to main.
  func isPointerOverMainTabStrip(for token: String) -> Bool {
    guard let main = store.entry(for: token)?.chrome?.main, main.isVisible else { return false }
    let frame = main.frame
    let strip = NSRect(x: frame.minX, y: frame.maxY - 48, width: frame.width, height: 48)
    return strip.contains(NSEvent.mouseLocation)
  }

  /// Reports active child window frames for `ctl` diagnostics.
  func windowFrames(sessionID: String, kind: String = "window") -> [[String: Any]] {
    store.allEntries(sessionID: sessionID, kind: kind).compactMap { token, entry in
      guard let win = entry.attachedWindow else { return nil }
      let frame = win.frame
      let content = win.contentRect(forFrameRect: frame).size
      let videoH = max(1, content.height - 46)
      return [
        "slot": token.slot,
        "epoch": token.epoch,
        "windowId": entry.windowID,
        "appName": entry.appName,
        "title": entry.title.isEmpty ? entry.appName : entry.title,
        "decoder": "VideoToolbox (GPU)",
        "x": Int(frame.origin.x.rounded()),
        "y": Int(frame.origin.y.rounded()),
        "width": Int(max(1, content.width).rounded()),
        "height": Int(videoH.rounded()),
      ]
    }
  }

  func unregister(_ token: String) {
    _ = store.unregister(token)
  }

  func unregisterAll(sessionID: String, kind: String? = nil) {
    _ = store.unregisterAll(sessionID: sessionID, kind: kind)
  }
}
