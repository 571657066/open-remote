// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import CoreImage
import CoreVideo
import Foundation
import Metal
import QuartzCore
import Flutter
import UIKit

/// iOS only; macOS shows HDR in its SDR view (RemoteNativeVideo).
/// HDR bypasses Flutter's SDR texture compositor. A platform view owns the
/// RGBA16F drawable. Its presentation callback confirms the actual output.
final class RemoteHDRVideo {
  private(set) var frame: RemoteColorFrame?
  private weak var surface: HDRSurface?
  var shown: ((UInt32) -> Void)?
  var unavailable: (() -> Void)?

  static var supported: Bool {
    #if targetEnvironment(simulator)
    // Simulator drawables cannot confirm HDR presentation.
    return false
    #else
    guard MTLCreateSystemDefaultDevice() != nil else { return false }
    if #available(iOS 16.0, *) {
      return UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .contains { $0.screen.potentialEDRHeadroom > 1 }
    }
    return false
    #endif
  }

  func attach(_ surface: HDRSurface) {
    self.surface = surface
    draw()
  }

  func push(_ frame: RemoteColorFrame) {
    self.frame = frame
    draw()
  }

  func clear() { frame = nil }

  func draw() {
    guard let surface, let frame else { return }
    guard surface.hasDisplay else { return }
    guard surface.hasHDR else {
      clear()
      unavailable?()
      return
    }
    surface.draw(frame)
  }
}

final class HDRSurface: UIView {
  private weak var video: RemoteHDRVideo?
  private let drawable = CAMetalLayer()
  private let queue: MTLCommandQueue?
  private var lastSerial: UInt32 = 0
  private var drawing = false
  private let colorContext: CIContext?
  private var presentedSerial: UInt32 = 0
  private var headroomCheck: DispatchWorkItem?

  init(video: RemoteHDRVideo?) {
    self.video = video
    let device = MTLCreateSystemDefaultDevice()
    queue = device?.makeCommandQueue()
    colorContext = device.map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) }
    super.init(frame: .zero)
    drawable.device = device
    drawable.pixelFormat = .rgba16Float
    drawable.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
    drawable.framebufferOnly = false
    drawable.allowsNextDrawableTimeout = true
    if #available(iOS 16.0, *) { drawable.wantsExtendedDynamicRangeContent = true }
    isUserInteractionEnabled = false
    layer.addSublayer(drawable)
    video?.attach(self)
  }

  required init?(coder: NSCoder) { return nil }

  var hasDisplay: Bool { window != nil && bounds.width > 0 && bounds.height > 0 }

  var hasHDR: Bool {
    if #available(iOS 16.0, *) { return (window?.windowScene?.screen.potentialEDRHeadroom ?? 1) > 1 }
    return false
  }

  private var currentHeadroom: CGFloat {
    if #available(iOS 16.0, *) { return window?.windowScene?.screen.currentEDRHeadroom ?? 1 }
    return 1
  }

  override func layoutSubviews() { super.layoutSubviews(); video?.draw() }
  override func didMoveToWindow() { super.didMoveToWindow(); video?.draw() }

  private func resizeDrawable() {
    guard let window else { return }
    let scale = window.windowScene?.screen.scale ?? 1
    let root = window.layer
    let toPixels = CGAffineTransform(scaleX: scale, y: scale)
    let pixels = VideoPixelAlignment.rect(layer.convert(bounds, to: root).applying(toPixels))
    guard !pixels.isEmpty else { return }
    let frame = layer.convert(pixels.applying(toPixels.inverted()), from: root)
    let x0 = layer.convert(bounds.origin, to: root)
    let x1 = layer.convert(CGPoint(x: bounds.maxX, y: bounds.minY), to: root)
    let sideways = abs(x1.y - x0.y) > abs(x1.x - x0.x)
    let size = sideways ? CGSize(width: pixels.height, height: pixels.width) : pixels.size
    guard drawable.frame != frame || drawable.drawableSize != size || drawable.contentsScale != scale else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    drawable.frame = frame
    drawable.contentsScale = scale
    if drawable.drawableSize != size {
      drawable.drawableSize = size
      lastSerial = 0
    }
    CATransaction.commit()
  }

  func draw(_ frame: RemoteColorFrame) {
    // Flutter can move the platform view through a parent without laying it out.
    resizeDrawable()
    guard !drawing, frame.serial != lastSerial, drawable.drawableSize.width >= 1, drawable.drawableSize.height >= 1,
          let queue, let colorContext, let target = drawable.nextDrawable(),
          let command = queue.makeCommandBuffer(),
          let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ),
          let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
    else { return }
    let image = CIImage(cvPixelBuffer: frame.decodedHDR, options: [.colorSpace: pq]).transformed(by:
      CGAffineTransform(scaleX: Double(target.texture.width) / Double(frame.width),
                        y: Double(target.texture.height) / Double(frame.height)))
    colorContext.render(image, to: target.texture, commandBuffer: command, bounds: image.extent, colorSpace: linear)
    drawing = true
    lastSerial = frame.serial
    #if !targetEnvironment(simulator)
    target.addPresentedHandler { [weak self] _ in
      DispatchQueue.main.async { [weak self] in self?.didPresent(frame.serial) }
    }
    #endif
    command.addCompletedHandler { [weak self] result in
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.drawing = false
        if result.status == .completed {
          self.video?.draw()
        } else {
          self.video?.unavailable?()
        }
      }
    }
    command.present(target)
    command.commit()
  }

  private func didPresent(_ serial: UInt32) {
    guard hasDisplay, video?.frame != nil else { return }
    presentedSerial = serial
    if currentHeadroom > 1 {
      headroomCheck?.cancel()
      headroomCheck = nil
      video?.shown?(serial)
    } else if headroomCheck == nil {
      let check = DispatchWorkItem { [weak self] in
        guard let self else { return }
        self.headroomCheck = nil
        guard self.hasDisplay, self.video?.frame != nil else { return }
        if self.currentHeadroom > 1 {
          self.video?.shown?(self.presentedSerial)
        } else {
          self.video?.clear()
          self.video?.unavailable?()
        }
      }
      headroomCheck = check
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250), execute: check)
    }
  }
}

final class HDRViewFactory: NSObject, FlutterPlatformViewFactory {
  let lookup: (String) -> RemoteHDRVideo?
  init(lookup: @escaping (String) -> RemoteHDRVideo?) { self.lookup = lookup }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    HDRPlatformContainer(surface: HDRSurface(video: lookup(args as? String ?? "")))
  }
}

private final class HDRPlatformContainer: NSObject, FlutterPlatformView {
  let surface: HDRSurface
  init(surface: HDRSurface) { self.surface = surface }
  func view() -> UIView { surface }
}
