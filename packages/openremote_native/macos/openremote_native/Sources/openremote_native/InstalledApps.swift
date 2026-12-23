// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AppKit
import CryptoKit
import FlutterMacOS

enum InstalledApps {
  private struct App {
    let id: String
    let bundleID: String
    let url: URL
    let name: String
  }

  private static let queue = DispatchQueue(label: "org.openremote.installed-apps", qos: .userInitiated)
  private static var cachedCatalog: [[String: Any]] = []
  private static var catalogIndex: [String: App] = [:]
  private static var scannedAt = Date.distantPast

  static func catalog(_ completion: @escaping ([[String: Any]]) -> Void) {
    queue.async {
      if Date().timeIntervalSince(scannedAt) >= 10 {
        let apps = scan().prefix(500)
        catalogIndex = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        cachedCatalog = apps.map { app in
          var item: [String: Any] = ["appId": app.id, "name": app.name]
          if let icon = png(for: app.url) { item["iconPng"] = FlutterStandardTypedData(bytes: icon) }
          return item
        }
        scannedAt = Date()
      }
      let items = cachedCatalog
      DispatchQueue.main.async { completion(items) }
    }
  }

  static func launch(
    _ id: String, authorized: @escaping () -> Bool,
    completion: @escaping (String, String) -> Void
  ) {
    queue.async {
      let apps = scan()
      var match = apps.first { $0.id == id }
      if match == nil, let previous = catalogIndex[id],
         !FileManager.default.fileExists(atPath: previous.url.path) {
        let candidates = apps.filter { $0.bundleID == previous.bundleID }
        if candidates.count == 1 { match = candidates.first }
      }
      let app = match
      DispatchQueue.main.async {
        guard authorized() else { return }
        guard let app else {
          completion("", "app_not_found")
          return
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
          .contains { $0.bundleURL?.resolvingSymlinksInPath() == app.url }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { application, error in
          DispatchQueue.main.async {
            if application != nil && error == nil {
              completion(running ? "activated" : "launched", "")
            } else {
              completion("", "launch_failed")
            }
          }
        }
      }
    }
  }

  private static func scan() -> [App] {
    let fm = FileManager.default
    let roots = [
      URL(fileURLWithPath: "/Applications"),
      URL(fileURLWithPath: "/System/Applications"),
      fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]
    var apps: [String: App] = [:]
    for root in roots {
      let canonicalRoot = root.resolvingSymlinksInPath()
      guard let entries = fm.enumerator(
        at: canonicalRoot, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
      ) else { continue }
      for case let url as URL in entries {
        if entries.level >= 2 { entries.skipDescendants() }
        guard url.pathExtension.lowercased() == "app",
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              info.isDirectory == true, info.isSymbolicLink != true else { continue }
        entries.skipDescendants()
        let path = url.resolvingSymlinksInPath().standardizedFileURL
        guard path.path.hasPrefix(canonicalRoot.path + "/"),
              let bundle = Bundle(url: path), let bundleID = bundle.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true else { continue }
        let name = fm.displayName(atPath: path.path)
        let hash = SHA256.hash(data: Data("\(bundleID)|\(path.path)".utf8)).prefix(12)
        let id = "mac:" + hash.map { String(format: "%02x", $0) }.joined()
        apps[id] = App(id: id, bundleID: bundleID, url: path, name: name)
      }
    }
    return apps.values.sorted {
      let order = $0.name.localizedStandardCompare($1.name)
      return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
    }
  }

  private static func png(for url: URL) -> Data? {
    guard let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    let icon = NSWorkspace.shared.icon(forFile: url.path)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    icon.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64),
              from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
  }
}
