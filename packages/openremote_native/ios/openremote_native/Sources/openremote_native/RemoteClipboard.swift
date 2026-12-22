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

import ImageIO
import UIKit
import UniformTypeIdentifiers

enum RemoteClipboard {
  private static let imageLimit = 8 << 20
  private static let textLimit = 128 << 10

  static var revision: String { String(UIPasteboard.general.changeCount) }

  static func read() -> [String: String]? {
    let clipboard = UIPasteboard.general
    if clipboard.hasImages {
      if let data = clipboard.data(forPasteboardType: UTType.png.identifier), let item = pngItem(data) { return item }
      if let image = clipboard.image, let item = imageItem(image) { return item }
    }
    return clipboard.hasStrings ? textItem(clipboard.string) : nil
  }

  static func write(_ item: [String: Any]) -> String? {
    guard let format = item["format"] as? String, let encoded = item["data"] as? String,
      encoded.utf8.count <= (imageLimit + 2) / 3 * 4, let data = Data(base64Encoded: encoded)
    else { return nil }
    let entry: [String: Any]
    switch format {
    case "text/plain":
      guard (1...textLimit).contains(data.count), let text = String(data: data, encoding: .utf8),
        !text.contains("\0") else { return nil }
      entry = [UTType.utf8PlainText.identifier: text]
    case "image/png":
      guard validPNG(data) else { return nil }
      entry = [UTType.png.identifier: data]
    default: return nil
    }
    if let expected = item["expectedRevision"] as? String, expected != revision { return nil }
    UIPasteboard.general.setItems([entry], options: [.localOnly: true])
    return revision
  }

  private static func pngItem(_ data: Data) -> [String: String]? {
    return validPNG(data) ? ["format": "image/png", "data": data.base64EncodedString()] : nil
  }

  private static func validPNG(_ data: Data) -> Bool {
    guard data.count <= imageLimit, let image = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetType(image) == UTType.png.identifier as CFString,
      let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
      let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
      height > 0, width > 0, width <= 40_000_000 / height else { return false }
    return true
  }

  private static func imageItem(_ image: UIImage) -> [String: String]? {
    guard let bitmap = image.cgImage, bitmap.height > 0, bitmap.width <= 40_000_000 / bitmap.height,
      let data = image.pngData() else { return nil }
    return pngItem(data)
  }

  private static func textItem(_ value: String?) -> [String: String]? {
    guard let value, !value.contains("\0"), let data = value.data(using: .utf8),
      (1...textLimit).contains(data.count) else { return nil }
    return ["format": "text/plain", "data": data.base64EncodedString()]
  }
}
