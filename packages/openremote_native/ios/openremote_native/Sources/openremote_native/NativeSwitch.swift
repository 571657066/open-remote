// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Flutter
import UIKit

#if compiler(>=6.2)
@available(iOS 26.0, *)
final class NativeSwitchFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    NativeSwitch(frame: frame, id: viewId, messenger: messenger, arguments: args)
  }
}

@available(iOS 26.0, *)
private final class NativeSwitch: NSObject, FlutterPlatformView {
  private let container: UIView
  private let toggle = UISwitch()
  private let channel: FlutterMethodChannel
  private var updating = false

  init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger, arguments: Any?) {
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    container.clipsToBounds = false
    channel = FlutterMethodChannel(name: "openremote_native/switch/\(id)", binaryMessenger: messenger)
    super.init()

    toggle.translatesAutoresizingMaskIntoConstraints = false
    toggle.addTarget(self, action: #selector(valueChanged), for: .valueChanged)
    container.addSubview(toggle)
    NSLayoutConstraint.activate([
      toggle.centerXAnchor.constraint(equalTo: container.centerXAnchor),
      toggle.centerYAnchor.constraint(equalTo: container.centerYAnchor),
    ])

    apply(arguments, animated: false)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.apply(call.arguments, animated: true)
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }

  func view() -> UIView { container }

  @objc private func valueChanged() {
    guard !updating, toggle.isEnabled else { return }
    channel.invokeMethod("changed", arguments: toggle.isOn)
  }

  private static func color(argb: Int) -> UIColor {
    let v = UInt32(truncatingIfNeeded: argb)
    return UIColor(
      red: CGFloat((v >> 16) & 0xFF) / 255,
      green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255,
      alpha: CGFloat((v >> 24) & 0xFF) / 255
    )
  }

  private func apply(_ arguments: Any?, animated: Bool) {
    guard let state = arguments as? [String: Any] else { return }
    updating = true
    defer { updating = false }

    let style: UIUserInterfaceStyle = state["dark"] as? Bool == true ? .dark : .light
    container.overrideUserInterfaceStyle = style
    toggle.overrideUserInterfaceStyle = style
    if let argb = state["tint"] as? Int {
      toggle.onTintColor = Self.color(argb: argb)
    }
    toggle.isEnabled = state["enabled"] as? Bool == true
    let on = state["value"] as? Bool == true
    if toggle.isOn != on {
      toggle.setOn(on, animated: animated)
    }
  }
}
#endif
