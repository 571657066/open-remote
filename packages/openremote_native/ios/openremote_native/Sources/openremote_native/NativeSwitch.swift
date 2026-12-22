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
