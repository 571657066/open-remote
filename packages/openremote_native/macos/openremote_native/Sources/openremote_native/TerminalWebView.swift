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

import Cocoa
import FlutterMacOS
import WebKit

/// Native WKWebView platform view for the macOS terminal console.
///
/// Avoids webview_flutter_wkwebview's Pigeon InstanceManager and WKUserScript
/// injection, which crashes with swift_dynamicCastFailure in multi-window
/// release builds on macOS 26.
final class TerminalWebViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    TerminalWebViewContainer(viewId: viewId, messenger: messenger)
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

private final class WeakTerminalScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: TerminalWebViewContainer?

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    target?.handleScriptMessage(message)
  }
}

private final class TerminalWebViewContainer: NSView, WKNavigationDelegate {
  private let webView: WKWebView
  private let channel: FlutterMethodChannel
  private var ready = false

  init(viewId: Int64, messenger: FlutterBinaryMessenger) {
    let config = WKWebViewConfiguration()
    config.defaultWebpagePreferences.allowsContentJavaScript = true
    let scriptProxy = WeakTerminalScriptHandler()
    config.userContentController.add(scriptProxy, name: "TerminalBridge")

    webView = WKWebView(frame: .zero, configuration: config)
    channel = FlutterMethodChannel(
      name: "openremote/terminal_webview_\(viewId)",
      binaryMessenger: messenger
    )
    super.init(frame: .zero)

    wantsLayer = true
    layer?.backgroundColor = NSColor.black.cgColor
    scriptProxy.target = self
    webView.navigationDelegate = self
    webView.autoresizingMask = [.width, .height]
    addSubview(webView)

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "loadHtml":
        guard let html = call.arguments as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "Expected HTML string", details: nil))
          return
        }
        self.ready = false
        self.webView.loadHTMLString(html, baseURL: nil)
        result(nil)
      case "eval":
        if let js = call.arguments as? String {
          self.webView.evaluateJavaScript(js, completionHandler: nil)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    webView.frame = bounds
  }

  deinit {
    channel.setMethodCallHandler(nil)
    webView.navigationDelegate = nil
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "TerminalBridge")
  }

  fileprivate func handleScriptMessage(_ message: WKScriptMessage) {
    if let raw = message.body as? String {
      channel.invokeMethod("message", arguments: raw)
    }
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let url = navigationAction.request.url?.absoluteString ?? ""
    let allowed = !ready && (url == "about:blank" || url.hasPrefix("data:"))
    decisionHandler(allowed ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard !ready else { return }
    ready = true
    channel.invokeMethod("ready", arguments: nil)
  }
}
