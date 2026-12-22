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
import AVFoundation
import ImageIO

/// The main screen's desktop picture as a JPEG thumbnail of at most 96 KiB
/// (what the server accepts), or nil when unavailable. Video (dynamic)
/// wallpapers use a frame one second in.
enum Wallpaper {
  static let limit = 96 * 1024

  /// Cheap fingerprint of the current desktop picture (path and modification
  /// time) to notice a change without decoding it.
  static func stamp() -> String? {
    guard let screen = NSScreen.screens.first,
      let url = NSWorkspace.shared.desktopImageURL(for: screen)?.resolvingSymlinksInPath()
    else { return nil }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    return "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
  }

  static func jpeg(completion: @escaping (Data?, String?) -> Void) {
    guard let screen = NSScreen.screens.first,
      let url = NSWorkspace.shared.desktopImageURL(for: screen)?.resolvingSymlinksInPath(),
      url.isFileURL
    else {
      completion(nil, "no desktop picture")
      return
    }
    DispatchQueue.global(qos: .utility).async {
      if let data = image(at: url) {
        completion(data, nil)
        return
      }
      // Not a still image: a dynamic (video) wallpaper, or unreadable.
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: 960, height: 960)
      generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: 1, preferredTimescale: 600))]) {
        _, frame, _, _, error in
        let data = frame.flatMap(encode)
        completion(data, data == nil ? "cannot read \(url.path): \(error?.localizedDescription ?? "no frame")" : nil)
      }
    }
  }

  private static func image(at url: URL) -> Data? {
    guard let file = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
      CGImageSourceGetCount(file) > 0
    else { return nil }
    let index = CGImageSourceGetPrimaryImageIndex(file)
    for maximum in [960, 720] {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maximum,
        kCGImageSourceShouldCacheImmediately: true,
      ]
      if let picture = CGImageSourceCreateThumbnailAtIndex(file, index, options as CFDictionary),
        let data = encode(picture)
      {
        return data
      }
    }
    return nil
  }

  private static func encode(_ image: CGImage) -> Data? {
    for quality in [0.75, 0.57, 0.39] {
      let output = NSMutableData()
      guard let encoder = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
        return nil
      }
      CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
      if CGImageDestinationFinalize(encoder), output.length <= limit {
        return output as Data
      }
    }
    return nil
  }
}
