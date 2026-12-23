// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Flutter
import UIKit

#if compiler(>=6.2)
@available(iOS 26.0, *)
final class GlassBarButtonFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    GlassBarButton(frame: frame, id: viewId, messenger: messenger, arguments: args)
  }
}

@available(iOS 26.0, *)
private final class GlassBarButton: NSObject, FlutterPlatformView {
  private let button: UIButton
  private let channel: FlutterMethodChannel

  init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger, arguments: Any?) {
    button = UIButton(type: .system)
    button.frame = frame
    channel = FlutterMethodChannel(name: "openremote_native/bar_button/\(id)", binaryMessenger: messenger)
    super.init()
    button.addTarget(self, action: #selector(activate), for: .primaryActionTriggered)
    button.isPointerInteractionEnabled = true
    button.showsLargeContentViewer = true
    button.addInteraction(UILargeContentViewerInteraction())
    apply(arguments)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.apply(call.arguments)
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }

  func view() -> UIView { button }

  @objc private func activate() {
    if button.isEnabled { channel.invokeMethod("press", arguments: nil) }
  }

  private func apply(_ arguments: Any?) {
    guard let state = arguments as? [String: Any], let label = state["label"] as? String else { return }
    button.overrideUserInterfaceStyle = state["dark"] as? Bool == true ? .dark : .light
    var config: UIButton.Configuration = state["prominent"] as? Bool == true ? .prominentGlass() : .glass()
    config.cornerStyle = .capsule
    config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
    if let name = state["symbol"] as? String, let image = UIImage(systemName: name) {
      config.image = image
      config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
    } else {
      config.title = label
      config.titleLineBreakMode = .byTruncatingTail
    }
    button.configuration = config
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.accessibilityLabel = label
    button.largeContentTitle = label
    button.isEnabled = state["enabled"] as? Bool == true
    button.isSelected = state["selected"] as? Bool == true
  }
}
#endif
