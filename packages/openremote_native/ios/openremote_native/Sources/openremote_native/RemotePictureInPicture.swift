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

import AVKit
import CoreMedia
import CoreVideo
import Foundation
import UIKit

@available(iOS 15.0, *)
@MainActor
final class RemotePictureInPicture: NSObject, AVPictureInPictureControllerDelegate,
  AVPictureInPictureSampleBufferPlaybackDelegate {
  private let display = AVSampleBufferDisplayLayer()
  private weak var source: UIView?
  private var controller: AVPictureInPictureController?
  private var observation: NSKeyValueObservation?
  private var completion: ((Bool) -> Void)?
  private var lastFrame = 0.0
  private var paused = false
  private let changed: (Bool) -> Void

  init(changed: @escaping (Bool) -> Void) {
    self.changed = changed
  }

  func start(frame: CVPixelBuffer, position: CGRect?, done: @escaping (Bool) -> Void) {
    guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported(),
      let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .flatMap(\.windows).first(where: \.isKeyWindow)
    else { return done(false) }
    let bounds = window.bounds
    let candidate = position?.intersection(bounds) ?? .null
    let view = UIView(frame: candidate.width > 0 && candidate.height > 0 ? candidate : bounds)
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    display.videoGravity = .resizeAspect
    display.frame = view.bounds
    view.layer.addSublayer(display)
    window.addSubview(view)
    source = view
    let controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: display, playbackDelegate: self))
    self.controller = controller
    controller.delegate = self
    controller.requiresLinearPlayback = true
    completion = done
    push(frame)
    observation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] player, _ in
      guard player.isPictureInPicturePossible else { return }
      DispatchQueue.main.async {
        guard let self, self.controller === player, self.observation != nil, self.completion != nil, !player.isPictureInPictureActive else { return }
        self.observation = nil
        player.startPictureInPicture()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak controller] in
      guard let self, let controller, self.controller === controller, self.completion != nil else { return }
      self.finish(started: false)
    }
  }

  func push(_ frame: CVPixelBuffer) {
    guard controller != nil, !paused else { return }
    let timestamp = ProcessInfo.processInfo.systemUptime
    guard timestamp - lastFrame >= 1.0 / 30.0 else { return }
    lastFrame = timestamp
    if display.status == .failed { display.flush() }
    guard display.isReadyForMoreMediaData else { return }
    var description: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: frame, formatDescriptionOut: &description) == noErr,
      let description else { return }
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: timestamp, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
    var buffer: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: frame,
      formatDescription: description, sampleTiming: &timing, sampleBufferOut: &buffer) == noErr, let buffer else { return }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) {
      let entry = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(entry, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    display.enqueue(buffer)
  }

  func stop() {
    if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    finish(started: false)
  }

  private func finish(started: Bool) {
    let done = completion
    completion = nil
    done?(started)
    if !started {
      observation = nil
      controller = nil
      source?.removeFromSuperview()
      display.removeFromSuperlayer()
      display.flushAndRemoveImage()
      paused = false
      changed(false)
    }
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    changed(true)
    finish(started: true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
    finish(started: false)
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
    finish(started: false)
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
    completion(source?.window != nil)
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
    paused = !playing
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { paused }

  func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

  func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion: @escaping () -> Void) {
    completion()
  }
}
