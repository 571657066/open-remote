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
