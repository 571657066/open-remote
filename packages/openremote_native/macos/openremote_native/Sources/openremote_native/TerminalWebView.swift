// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
