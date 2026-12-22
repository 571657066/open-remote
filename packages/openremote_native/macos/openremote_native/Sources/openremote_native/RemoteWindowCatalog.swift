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
import Darwin
import Foundation
import ScreenCaptureKit

@available(macOS 12.3, *)
enum RemoteWindowCatalog {
  struct ListedWindow {
    let windowID: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let frame: CGRect
    let scale: Double
    let minimized: Bool
    let iconKey: String
  }

  struct WindowBoundsInfo {
    let exists: Bool
    let isOnScreen: Bool
    let pid: pid_t
    let frame: CGRect
    let layer: Int
    let title: String
  }

  struct PopupWindowInfo {
    let windowID: CGWindowID
    let frame: CGRect
    let layer: Int
  }

  private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
  private static let axGetWindow: AXGetWindowFn? = {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { return nil }
    return unsafeBitCast(sym, to: AXGetWindowFn.self)
  }()

  private static let ignoredBundleIDs: Set<String> = [
    "com.apple.dock",
    "com.apple.WindowManager",
    "com.apple.controlcenter",
    "com.apple.notificationcenterui",
    "com.apple.Spotlight",
    "com.apple.SystemUIServer",
    "com.apple.loginwindow",
  ]

  private static var iconCache: [String: String] = [:]
  private static var iconCacheOrder: [String] = []
  private static let maxIconCacheEntries = 128

  private static func stableIconKey(for app: NSRunningApplication, pid: pid_t) -> String {
    if let bid = app.bundleIdentifier, !bid.isEmpty {
      let cleaned = String(bid.prefix(58))
      return "b_\(cleaned)"
    }
    return "pid_\(pid)"
  }

  private static func cachedIconBase64(for app: NSRunningApplication, key: String) -> String? {
    if let cached = iconCache[key] { return cached }
    guard let icon = app.icon else { return nil }
    guard let b64 = encodeIconPNG(icon, size: 32) ?? encodeIconPNG(icon, size: 24) else { return nil }
    iconCache[key] = b64
    iconCacheOrder.removeAll { $0 == key }
    iconCacheOrder.append(key)
    while iconCacheOrder.count > maxIconCacheEntries {
      let oldest = iconCacheOrder.removeFirst()
      iconCache.removeValue(forKey: oldest)
    }
    return b64
  }

  /// Returns shareable application windows plus deduplicated 32x32 PNG base64 icons.
  /// Any icon key already listed in `knownIcons` is omitted from `icons` to avoid retransmitting.
  @MainActor
  static func enumerate(knownIcons: Set<String> = []) async -> (windows: [[String: Any]], icons: [String: String]) {
    let ownPID = ProcessInfo.processInfo.processIdentifier
    let running = NSWorkspace.shared.runningApplications
    var appByPID: [pid_t: NSRunningApplication] = [:]
    for app in running where app.processIdentifier != ownPID {
      if app.activationPolicy == .regular {
        if let bid = app.bundleIdentifier, ignoredBundleIDs.contains(bid) { continue }
        appByPID[app.processIdentifier] = app
      }
    }

    let cgInfo = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    var cgByID: [CGWindowID: [String: Any]] = [:]
    var zOrder: [CGWindowID: Int] = [:]
    for (idx, item) in cgInfo.enumerated() {
      guard let rawID = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
      cgByID[rawID] = item
      zOrder[rawID] = idx
    }

    let scWindows: [SCWindow]
    if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) {
      scWindows = content.windows
    } else {
      scWindows = []
    }

    var results: [ListedWindow] = []
    var seenIDs = Set<CGWindowID>()
    var icons: [String: String] = [:]

    func appendWindow(windowID: CGWindowID, pid: pid_t, title: String, frame: CGRect, minimized: Bool) {
      guard windowID != 0, !seenIDs.contains(windowID), let app = appByPID[pid] else { return }
      guard frame.width >= 120, frame.height >= 80 else { return }
      seenIDs.insert(windowID)
      let appName = app.localizedName ?? app.bundleIdentifier ?? "App"
      let resolvedTitle = title.isEmpty ? appName : title
      let iconKey = stableIconKey(for: app, pid: pid)
      if !knownIcons.contains(iconKey), icons[iconKey] == nil,
         let b64 = cachedIconBase64(for: app, key: iconKey) {
        icons[iconKey] = b64
      }
      results.append(ListedWindow(
        windowID: windowID,
        pid: pid,
        appName: appName,
        title: resolvedTitle,
        frame: frame,
        scale: backingScale(for: frame),
        minimized: minimized,
        iconKey: iconKey
      ))
    }

    // 1. Visible normal windows from ScreenCaptureKit (authoritative for capturable desktopIndependentWindow).
    for win in scWindows {
      guard let pid = win.owningApplication?.processID, appByPID[pid] != nil else { continue }
      guard win.windowLayer == 0 else { continue }
      let id = win.windowID
      let cg = cgByID[id]
      let isOnScreen = (cg?[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? win.isOnScreen
      let alpha = (cg?[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
      if alpha <= 0.01 { continue }
      let axMinimized = isAXMinimized(pid: pid, windowID: id, frame: win.frame)
      if !isOnScreen && !axMinimized { continue }
      let title = (win.title?.isEmpty == false ? win.title : nil)
        ?? (cg?[kCGWindowName as String] as? String)
        ?? axTitle(pid: pid, windowID: id, frame: win.frame)
        ?? ""
      appendWindow(windowID: id, pid: pid, title: title, frame: win.frame, minimized: axMinimized)
    }

    // 2. Fallback: include minimized / off-screen standard windows discoverable via AX + CGWindowList.
    for (pid, _) in appByPID {
      for axWin in axWindows(for: pid) {
        guard let wid = cgWindowID(for: axWin) else { continue }
        if seenIDs.contains(wid) { continue }
        guard let cg = cgByID[wid] else { continue }
        let layer = (cg[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        if layer != 0 { continue }
        guard let boundsDict = cg[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict) else { continue }
        let minimized = axBool(axWin, kAXMinimizedAttribute as CFString)
        let isOnScreen = (cg[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
        if !isOnScreen && !minimized { continue }
        let title = axString(axWin, kAXTitleAttribute as CFString)
          ?? (cg[kCGWindowName as String] as? String)
          ?? ""
        appendWindow(windowID: wid, pid: pid, title: title, frame: rect, minimized: minimized)
      }
    }

    results.sort { a, b in
      if a.minimized != b.minimized { return !a.minimized }
      return (zOrder[a.windowID] ?? Int.max) < (zOrder[b.windowID] ?? Int.max)
    }

    let wire: [[String: Any]] = results.map { item in
      [
        "windowId": UInt64(item.windowID),
        "pid": Int(item.pid),
        "appName": item.appName,
        "title": item.title,
        "width": Int(item.frame.width.rounded()),
        "height": Int(item.frame.height.rounded()),
        "scale": item.scale,
        "minimized": item.minimized,
        "iconKey": item.iconKey,
      ]
    }
    return (wire, icons)
  }

  static func windowBounds(_ windowID: CGWindowID) -> WindowBoundsInfo {
    guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
          let info = list.first,
          let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: boundsDict)
    else {
      return WindowBoundsInfo(exists: false, isOnScreen: false, pid: 0, frame: .zero, layer: 0, title: "")
    }
    let pid = pid_t((info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
    let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
    let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
    let title = (info[kCGWindowName as String] as? String) ?? ""
    return WindowBoundsInfo(exists: true, isOnScreen: onScreen, pid: pid, frame: rect, layer: layer, title: title)
  }

  /// Finds visible floating menus/popovers/dialogs belonging to the same app process near [mainRect].
  static func affiliatedPopups(pid: pid_t, excluding mainWindowID: CGWindowID, near mainRect: CGRect) -> [PopupWindowInfo] {
    guard pid > 0,
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return [] }
    let displayBounds = displayBoundsFor(point: CGPoint(x: mainRect.midX, y: mainRect.midY))
    let searchArea = mainRect.insetBy(dx: -120, dy: -120)
    var popups: [PopupWindowInfo] = []
    for item in list {
      let ownerPID = pid_t((item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0)
      guard ownerPID == pid else { continue }
      guard let wid = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value, wid != mainWindowID else { continue }
      let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
      // Layer 1..399 captures sheets/popovers (3..19) and NSMenu context menus (101), while
      // skipping Dock (20), MainMenu (24), menu-bar NSStatusItem windows (25), and drag previews (500+).
      guard layer > 0 && layer < 400 else { continue }
      if layer == 20 || layer == 24 || layer == 25 { continue }
      let alpha = (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
      guard alpha > 0.01 else { continue }
      guard let boundsDict = item[kCGWindowBounds as String] as? NSDictionary,
            let rect = CGRect(dictionaryRepresentation: boundsDict),
            rect.width >= 30, rect.height >= 20, rect.intersects(searchArea) else { continue }
      // Never expand into the macOS menu bar strip for status/helper windows owned by the same PID.
      if layer < 100 && rect.minY <= displayBounds.minY + 1 && rect.maxY <= displayBounds.minY + 44 {
        continue
      }
      popups.append(PopupWindowInfo(windowID: wid, frame: rect, layer: layer))
    }
    // CGWindowListCopyWindowInfo is front-to-back; reverse for back-to-front compositing.
    return popups.reversed()
  }

  static func backingScale(for quartzRect: CGRect) -> Double {
    let center = CGPoint(x: quartzRect.midX, y: quartzRect.midY)
    var displayID: CGDirectDisplayID = 0
    var count: UInt32 = 0
    if CGGetDisplaysWithPoint(center, 1, &displayID, &count) == .success, count > 0 {
      if let screen = NSScreen.screens.first(where: {
        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
      }) {
        return Double(max(1.0, screen.backingScaleFactor))
      }
    }
    return Double(max(1.0, NSScreen.main?.backingScaleFactor ?? 2.0))
  }

  static func appName(for pid: pid_t) -> String {
    NSRunningApplication(processIdentifier: pid)?.localizedName ?? "App"
  }

  static func isScreenLocked() -> Bool {
    guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    if let locked = dict["CGSSessionScreenIsLocked"] as? Bool, locked { return true }
    if let lockedNum = dict["CGSSessionScreenIsLocked"] as? NSNumber, lockedNum.boolValue { return true }
    return false
  }

  static func isMinimized(pid: pid_t, windowID: CGWindowID) -> Bool {
    let bounds = windowBounds(windowID)
    guard bounds.exists else { return false }
    if bounds.isOnScreen { return false }
    return isAXMinimized(pid: pid, windowID: windowID, frame: bounds.frame)
  }

  @discardableResult
  static func raiseWindow(windowID: CGWindowID, pid: pid_t, atScreenPoint point: CGPoint? = nil, forKeyboard: Bool = false) -> Bool {
    guard AXIsProcessTrusted(), pid > 0 else { return false }
    let info = windowBounds(windowID)
    guard info.exists else { return false }
    let popups = affiliatedPopups(pid: pid, excluding: windowID, near: info.frame)
    if let point, popups.contains(where: { $0.frame.contains(point) }) {
      // Clicking inside an open same-process context menu or popover: never raise the main window above it.
      return true
    }
    if forKeyboard && !popups.isEmpty {
      // Keep open popup/menu intact while delivering keyboard shortcuts/arrows.
      return true
    }
    let app = NSRunningApplication(processIdentifier: pid)
    if let axWin = findAXWindow(pid: pid, windowID: windowID, frame: info.frame) {
      if axBool(axWin, kAXMinimizedAttribute as CFString) {
        AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
      }
      AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
      AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
    }
    let axApp = AXUIElementCreateApplication(pid)
    AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    app?.activate(options: [.activateIgnoringOtherApps])
    return true
  }

  /// Resizes the remote window via AXUIElement and returns the resulting logical size.
  static func resizeWindow(windowID: CGWindowID, pid: pid_t, width: Int, height: Int) -> CGSize? {
    guard AXIsProcessTrusted(), pid > 0 else { return nil }
    let info = windowBounds(windowID)
    guard info.exists, let axWin = findAXWindow(pid: pid, windowID: windowID, frame: info.frame) else { return nil }
    if axBool(axWin, kAXMinimizedAttribute as CFString) {
      AXUIElementSetAttributeValue(axWin, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
    var settable: DarwinBoolean = false
    guard AXUIElementIsAttributeSettable(axWin, kAXSizeAttribute as CFString, &settable) == .success, settable.boolValue else {
      return info.frame.size
    }
    let displayBounds = displayBoundsFor(point: CGPoint(x: info.frame.midX, y: info.frame.midY))
    let clampedW = min(max(Double(width), 160), max(320, displayBounds.width))
    let clampedH = min(max(Double(height), 120), max(240, displayBounds.height - 28))

    // Nudge origin inward if growing would push the window off the display's right/bottom edge.
    var pos = info.frame.origin
    if pos.x + clampedW > displayBounds.maxX { pos.x = max(displayBounds.minX, displayBounds.maxX - clampedW) }
    if pos.y + clampedH > displayBounds.maxY { pos.y = max(displayBounds.minY + 25, displayBounds.maxY - clampedH) }
    if pos != info.frame.origin {
      var cgPos = pos
      if let val = AXValueCreate(.cgPoint, &cgPos) {
        AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, val)
      }
    }
    var targetSize = CGSize(width: clampedW, height: clampedH)
    if let val = AXValueCreate(.cgSize, &targetSize) {
      AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, val)
    }
    let updated = windowBounds(windowID)
    return updated.exists ? updated.frame.size : targetSize
  }

  private static func displayBoundsFor(point: CGPoint) -> CGRect {
    var displayID: CGDirectDisplayID = CGMainDisplayID()
    var count: UInt32 = 0
    _ = CGGetDisplaysWithPoint(point, 1, &displayID, &count)
    return CGDisplayBounds(displayID)
  }

  private static func axWindows(for pid: pid_t) -> [AXUIElement] {
    guard AXIsProcessTrusted() else { return [] }
    let app = AXUIElementCreateApplication(pid)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
          let list = value as? [AXUIElement] else { return [] }
    return list
  }

  private static func cgWindowID(for element: AXUIElement) -> CGWindowID? {
    guard let fn = axGetWindow else { return nil }
    var wid: CGWindowID = 0
    return fn(element, &wid) == .success && wid != 0 ? wid : nil
  }

  private static func findAXWindow(pid: pid_t, windowID: CGWindowID, frame: CGRect) -> AXUIElement? {
    let windows = axWindows(for: pid)
    for win in windows {
      if let wid = cgWindowID(for: win), wid == windowID { return win }
    }
    for win in windows {
      if let axFrame = axRect(win),
         abs(axFrame.origin.x - frame.origin.x) <= 4,
         abs(axFrame.origin.y - frame.origin.y) <= 4,
         abs(axFrame.width - frame.width) <= 4,
         abs(axFrame.height - frame.height) <= 4 {
        return win
      }
    }
    return nil
  }

  private static func isAXMinimized(pid: pid_t, windowID: CGWindowID, frame: CGRect) -> Bool {
    guard let win = findAXWindow(pid: pid, windowID: windowID, frame: frame) else { return false }
    return axBool(win, kAXMinimizedAttribute as CFString)
  }

  private static func axTitle(pid: pid_t, windowID: CGWindowID, frame: CGRect) -> String? {
    guard let win = findAXWindow(pid: pid, windowID: windowID, frame: frame) else { return nil }
    return axString(win, kAXTitleAttribute as CFString)
  }

  private static func axBool(_ element: AXUIElement, _ attr: CFString) -> Bool {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attr, &value) == .success else { return false }
    return (value as? NSNumber)?.boolValue ?? false
  }

  private static func axString(_ element: AXUIElement, _ attr: CFString) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attr, &value) == .success else { return nil }
    return value as? String
  }

  private static func axRect(_ element: AXUIElement) -> CGRect? {
    var posVal: CFTypeRef?
    var sizeVal: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posVal) == .success,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeVal) == .success,
          let posRef = posVal, let sizeRef = sizeVal else { return nil }
    var pos = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pos),
          AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: pos, size: size)
  }

  private static func encodeIconPNG(_ image: NSImage, size: Int) -> String? {
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]), data.count <= 8192 else { return nil }
    return data.base64EncodedString()
  }
}
