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

import CoreGraphics
import Foundation

/// The screen's resolutions, as System Settings › Displays offers them:
/// HiDPI ("looks like") modes and plain ones.
enum DisplayModes {
  static func all(_ display: CGDirectDisplayID) -> [CGDisplayMode] {
    let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    return (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []).filter { $0.isUsableForDesktopGUI() }
  }

  static func id(_ mode: CGDisplayMode) -> String {
    "\(mode.width)x\(mode.height)@\(mode.pixelWidth / max(mode.width, 1))"
  }

  /// Distinct modes, largest first, and the current one's ID.
  static func list(_ display: CGDirectDisplayID) -> (modes: [[String: Any]], current: String) {
    let active = current(display)
    let currentID = active.map(id) ?? ""
    let available = all(display) + (active.map { [$0] } ?? [])
    let rates = Dictionary(grouping: available, by: id).mapValues { modes in
      Set(modes.compactMap { Timing($0)?.refreshMilliHz }).sorted(by: >)
    }
    var seen = Set<String>()
    var choices = Array(available
      .sorted(by: { ($0.pixelWidth, $0.width) > ($1.pixelWidth, $1.width) })
      .filter { seen.insert(id($0)).inserted }.prefix(40))
    if let active, !choices.contains(where: { id($0) == currentID }) {
      if choices.count == 40 { choices.removeLast() }
      choices.append(active)
    }
    let modes: [[String: Any]] = choices.map { mode in
      [
        "id": id(mode), "width": mode.width, "height": mode.height, "pixelWidth": mode.pixelWidth,
        "pixelHeight": mode.pixelHeight, "refreshRates": Array((rates[id(mode)] ?? []).prefix(128)),
      ]
    }
    return (modes, currentID)
  }

  struct Timing: Hashable {
    struct Size: Hashable {
      let width: Int
      let height: Int
    }

    let size: Size
    let refreshMilliHz: Int

    init?(_ mode: CGDisplayMode) {
      guard mode.refreshRate.isFinite, (1...1000).contains(mode.refreshRate),
        (320...16384).contains(mode.pixelWidth), (240...16384).contains(mode.pixelHeight)
      else { return nil }
      size = Size(width: mode.pixelWidth, height: mode.pixelHeight)
      refreshMilliHz = Int((mode.refreshRate * 1000).rounded())
    }

    var json: [String: Int] {
      ["width": size.width, "height": size.height, "refreshMilliHz": refreshMilliHz]
    }
  }

  static func virtualTimings(_ display: CGDirectDisplayID, advertisedRatesMilliHz: [Int] = []) -> [String: Any] {
    guard let active = current(display), let current = Timing(active) else { return [:] }
    let backing = active.pixelWidth / max(active.width, 1)
    let modesAtCurrentScale = all(display).filter { $0.pixelWidth / max($0.width, 1) == backing }
    let available = Set(modesAtCurrentScale.compactMap(Timing.init)).union([current])
    let resolutions = Dictionary(grouping: available, by: \.size)
    let sizes = resolutions.keys.sorted { ($0.width, $0.height) > ($1.width, $1.height) }
    let modes: [[String: Any]] = sizes.prefix(256).map { size in
      let rates = Set((resolutions[size] ?? []).map(\.refreshMilliHz))
        .union(advertisedRatesMilliHz)
        .sorted(by: >)
      return ["width": size.width, "height": size.height, "refreshRates": Array(rates.prefix(128))]
    }
    return ["currentMode": current.json, "virtualModes": modes]
  }

  static func matching(_ id: String, refreshMilliHz: Int, on display: CGDirectDisplayID) -> CGDisplayMode? {
    all(display).first { matches($0, id: id, refreshMilliHz: refreshMilliHz) }
  }

  static func matches(_ mode: CGDisplayMode, id: String, refreshMilliHz: Int) -> Bool {
    guard Self.id(mode) == id else { return false }
    if refreshMilliHz == 0 {
      // Some WindowServer versions report the default mode as 59.94 or unknown.
      return mode.refreshRate == 0 || abs(mode.refreshRate - 60) < 0.5
    }
    return Timing(mode)?.refreshMilliHz == refreshMilliHz
  }

  static func current(_ display: CGDirectDisplayID) -> CGDisplayMode? { CGDisplayCopyDisplayMode(display) }

  static func canChangePrimary(_ displays: [CGDirectDisplayID]) -> Bool {
    // Setting an origin on a mirrored display would break its mirror set.
    displays.count > 1 && displays.allSatisfy { CGDisplayIsInMirrorSet($0) == 0 }
  }

  static func setPrimary(_ display: CGDirectDisplayID, among displays: [CGDirectDisplayID]) -> Bool {
    if CGMainDisplayID() == display { return true }
    guard displays.contains(display), canChangePrimary(displays) else { return false }
    let origin = CGDisplayBounds(display).origin
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
    // The main display owns (0, 0). Translate every display by the same
    // offset to preserve the desktop arrangement.
    for id in displays {
      let point = CGDisplayBounds(id).origin
      guard let x = Int32(exactly: (point.x - origin.x).rounded()),
        let y = Int32(exactly: (point.y - origin.y).rounded()),
        CGConfigureDisplayOrigin(config, id, x, y) == .success
      else {
        CGCancelDisplayConfiguration(config)
        return false
      }
    }
    return CGCompleteDisplayConfiguration(config, .forAppOnly) == .success && CGMainDisplayID() == display
  }

  /// Accepts a mode ID with an optional exact refresh rate in millihertz.
  @discardableResult static func apply(_ id: String, on display: CGDirectDisplayID) -> Bool {
    let fields = id.split(separator: "@", omittingEmptySubsequences: false)
    if fields.count == 3 {
      let expectedID = fields.prefix(2).joined(separator: "@")
      let previous = current(display)
      guard let rate = Int(fields[2]), (1_000...1_000_000).contains(rate),
        let mode = matching(expectedID, refreshMilliHz: rate, on: display),
        apply(mode, on: display)
      else { return false }
      if let applied = current(display), matches(applied, id: expectedID, refreshMilliHz: rate) {
        return true
      }
      if let previous { apply(previous, on: display) }
      return false
    }
    guard let mode = all(display).filter({ Self.id($0) == id }).max(by: { $0.refreshRate < $1.refreshRate }) else {
      return false
    }
    return apply(mode, on: display)
  }

  @discardableResult static func apply(_ mode: CGDisplayMode, on display: CGDirectDisplayID) -> Bool {
    var config: CGDisplayConfigRef?
    guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
    guard CGConfigureDisplayWithDisplayMode(config, display, mode, nil) == .success else {
      CGCancelDisplayConfiguration(config)
      return false
    }
    return CGCompleteDisplayConfiguration(config, .forSession) == .success
  }
}
