// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
