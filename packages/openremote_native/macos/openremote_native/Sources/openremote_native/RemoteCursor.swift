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
import CoreGraphics
import Darwin

/// Samples the window server's current cursor for the selected screen.
final class RemoteCursorSampler {
  // Older macOS versions exposed this in Core Graphics. Resolve it
  // optionally so an OS without it can still provide the cursor image.
  private static let cursorVisible: (() -> Bool)? = {
    guard let symbol = dlsym(dlopen(nil, RTLD_LAZY), "CGCursorIsVisible") else { return nil }
    let query = unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)
    return { query() != 0 }
  }()
  private var shape: (png: String, size: NSSize, hotSpot: NSPoint)?
  private var nextShapeSample: TimeInterval = 0
  private var lastSent: TimeInterval = 0
  private var lastState: NSDictionary?

  func sample(display: CGDirectDisplayID, now: TimeInterval) -> [String: Any]? {
    let state = snapshot(display: display, now: now)
    guard lastState?.isEqual(to: state) != true || now - lastSent >= 0.5 else { return nil }
    lastState = NSDictionary(dictionary: state)
    lastSent = now
    return state
  }

  private func snapshot(display: CGDirectDisplayID, now: TimeInterval) -> [String: Any] {
    let unavailable = ["available": false, "visible": false]
    guard display != 0, let position = CGEvent(source: nil)?.location else { return unavailable }
    let bounds = CGDisplayBounds(display)
    guard !bounds.isEmpty else { return unavailable }
    let visible = bounds.contains(position) && Self.cursorVisible?() != false
    if now >= nextShapeSample {
      nextShapeSample = now + 0.033
      shape = Self.systemShape()
    }
    guard let shape else { return visible ? unavailable : ["available": true, "visible": false] }
    return [
      "available": true, "visible": visible,
      "x": visible ? (position.x - bounds.minX) / bounds.width : 0,
      "y": visible ? (position.y - bounds.minY) / bounds.height : 0,
      "width": shape.size.width / bounds.width,
      "height": shape.size.height / bounds.height,
      "logicalWidth": shape.size.width,
      "logicalHeight": shape.size.height,
      "hotX": min(1, max(0, shape.hotSpot.x / shape.size.width)),
      "hotY": min(1, max(0, shape.hotSpot.y / shape.size.height)),
      "png": shape.png,
    ]
  }

  private static func encodePNG(_ image: NSImage, maxPixels: Int) -> Data? {
    let size = image.size
    guard size.width > 0, size.height > 0 else { return nil }
    if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
       cg.width <= maxPixels, cg.height <= maxPixels,
       let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]),
       png.count <= 5500 {
      return png
    }
    let scale = min(Double(maxPixels) / Double(size.width), Double(maxPixels) / Double(size.height), 2.0)
    let pxW = max(1, Int((Double(size.width) * scale).rounded()))
    let pxH = max(1, Int((Double(size.height) * scale).rounded()))
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = NSSize(width: pxW, height: pxH)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: pxW, height: pxH), from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]), png.count <= 5500 else { return nil }
    return png
  }

  private static func systemShape() -> (String, NSSize, NSPoint)? {
    guard let cursor = NSCursor.currentSystem else { return nil }
    let image = cursor.image
    let size = image.size
    guard size.width > 0, size.height > 0 else { return nil }
    for limit in [64, 48, 32] {
      if let png = encodePNG(image, maxPixels: limit) {
        return (png.base64EncodedString(), size, cursor.hotSpot)
      }
    }
    return nil
  }
}

/// Builds and caches native `NSCursor` instances from remote host PNG cursor snapshots.
final class RemoteCursorCache {
  static let shared = RemoteCursorCache()

  private struct Entry {
    let png: Data
    let logicalW: Int
    let logicalH: Int
    let hotX: Int
    let hotY: Int
    let cursor: NSCursor
  }

  private var entries: [Entry] = []
  private let limit = 32

  func cursor(png: Data, logicalWidth: Double, logicalHeight: Double, hotX: Double, hotY: Double) -> NSCursor? {
    guard !png.isEmpty else { return nil }
    guard let rep = NSBitmapImageRep(data: png), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
    let rawW = logicalWidth >= 8 && logicalWidth <= 96
      ? logicalWidth
      : (rep.pixelsWide >= 48 ? Double(rep.pixelsWide) / 2.0 : Double(rep.pixelsWide))
    let rawH = logicalHeight >= 8 && logicalHeight <= 96
      ? logicalHeight
      : (rep.pixelsHigh >= 48 ? Double(rep.pixelsHigh) / 2.0 : Double(rep.pixelsHigh))
    let w = max(12.0, min(96.0, rawW))
    let h = max(12.0, min(96.0, rawH))
    let hx = min(w - 1, max(0, hotX * w))
    let hy = min(h - 1, max(0, hotY * h))
    let keyW = Int((w * 10).rounded())
    let keyH = Int((h * 10).rounded())
    let keyHX = Int((hx * 10).rounded())
    let keyHY = Int((hy * 10).rounded())

    if let idx = entries.firstIndex(where: {
      $0.logicalW == keyW && $0.logicalH == keyH && $0.hotX == keyHX && $0.hotY == keyHY && $0.png == png
    }) {
      let found = entries.remove(at: idx)
      entries.append(found)
      return found.cursor
    }

    let image = NSImage(size: NSSize(width: w, height: h))
    rep.size = NSSize(width: w, height: h)
    image.addRepresentation(rep)
    let cursor = NSCursor(image: image, hotSpot: NSPoint(x: hx, y: hy))
    entries.append(Entry(png: png, logicalW: keyW, logicalH: keyH, hotX: keyHX, hotY: keyHY, cursor: cursor))
    if entries.count > limit { entries.removeFirst() }
    return cursor
  }
}

/// Receives AppKit `cursorUpdate:` notifications for a Flutter view without subclassing it.
final class RemoteCursorTracker: NSResponder {
  var activeCursor: NSCursor?
  private weak var view: NSView?
  private var area: NSTrackingArea?

  func attach(to target: NSView) {
    if view === target, area != nil { return }
    detach()
    view = target
    let tracking = NSTrackingArea(
      rect: .zero,
      options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    target.addTrackingArea(tracking)
    area = tracking
  }

  func detach() {
    if let view, let area { view.removeTrackingArea(area) }
    area = nil
    view = nil
    activeCursor = nil
  }

  override func cursorUpdate(with event: NSEvent) {
    if let cursor = activeCursor {
      cursor.set()
    }
  }
}
