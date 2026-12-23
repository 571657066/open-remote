// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AppKit
import ImageIO
import UniformTypeIdentifiers

enum RemoteClipboard {
  static let imageLimit = 8 << 20
  static let textLimit = 128 << 10
  static let frameLimit = (imageLimit + 2) / 3 * 4 + 1024

  static var revision: String { String(NSPasteboard.general.changeCount) }

  static func read(from board: NSPasteboard = .general) -> [String: String]? {
    guard let types = board.types, !types.contains(.fileURL) else { return nil }
    for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg")]
      where types.contains(type) {
      if let bytes = board.data(forType: type), let png = pngData(bytes, alreadyPNG: type == .png) {
        return ["format": "image/png", "data": png.base64EncodedString()]
      }
    }
    guard let text = board.string(forType: .string), !text.contains("\0"),
      let bytes = text.data(using: .utf8), (1...textLimit).contains(bytes.count) else { return nil }
    return ["format": "text/plain", "data": bytes.base64EncodedString()]
  }

  static func write(_ item: [String: Any], to board: NSPasteboard = .general) -> String? {
    guard let format = item["format"] as? String, let encoded = item["data"] as? String,
      encoded.utf8.count < frameLimit, let bytes = Data(base64Encoded: encoded) else { return nil }
    let entry = NSPasteboardItem()
    switch format {
    case "text/plain":
      guard (1...textLimit).contains(bytes.count), let text = String(data: bytes, encoding: .utf8),
        !text.contains("\0"), entry.setString(text, forType: .string) else { return nil }
    case "image/png":
      guard let png = pngData(bytes, alreadyPNG: true), entry.setData(png, forType: .png) else { return nil }
    default: return nil
    }
    if let expected = item["expectedRevision"] as? String, expected != String(board.changeCount) { return nil }
    board.clearContents()
    return board.writeObjects([entry]) ? String(board.changeCount) : nil
  }

  static func reply(to clip: [String: Any]) -> [String: Any]? {
    guard let id = clip["id"] as? String else { return nil }
    switch clip["action"] as? String {
    case "read":
      let current = revision
      let known = clip["revision"] as? String
      if known == "baseline" || known == current {
        return ["id": id, "action": "unchanged", "revision": current]
      }
      if let item = read() {
        return item.merging(["id": id, "action": "data", "revision": current]) { current, _ in current }
      }
      return ["id": id, "action": "unavailable", "revision": current]
    case "write":
      if let current = write(clip) {
        return ["id": id, "action": "written", "revision": current]
      }
      return ["id": id, "action": "unavailable"]
    default: return nil
    }
  }

  private static func pngData(_ bytes: Data, alreadyPNG: Bool) -> Data? {
    guard bytes.count <= 160 << 20, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0, width <= 40_000_000 / height else { return nil }
    if alreadyPNG {
      return bytes.count <= imageLimit && CGImageSourceGetType(source) == UTType.png.identifier as CFString ? bytes : nil
    }
    guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let result = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) && result.length <= imageLimit ? result as Data : nil
  }
}
