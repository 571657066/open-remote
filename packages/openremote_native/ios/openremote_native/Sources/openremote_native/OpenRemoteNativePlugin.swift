// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AVFoundation
import CoreText
import Flutter
import Metal
import UIKit

/// iOS side of openremote_native: OS info and the system tab bar as a platform
/// view (`openremote_native/tabbar`). On iOS 26 a plain `UITabBar` renders with
/// Liquid Glass; earlier versions get the classic bar.
public class OpenRemoteNativePlugin: NSObject, FlutterPlugin {
  private var remote: RemoteChannel?
  private var glassBarButtons = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    MainThreadWatchdog.shared.start()
    let channel = FlutterMethodChannel(name: "openremote_native", binaryMessenger: registrar.messenger())
    let instance = OpenRemoteNativePlugin()
    instance.remote = RemoteChannel(registrar: registrar)
    registrar.addMethodCallDelegate(instance, channel: channel)
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      registrar.register(GlassBarButtonFactory(messenger: registrar.messenger()), withId: "openremote_native/bar_button")
      registrar.register(NativeSwitchFactory(messenger: registrar.messenger()), withId: "openremote_native/switch")
      instance.glassBarButtons = true
    }
    #endif
    registrar.register(TabBarFactory(messenger: registrar.messenger()), withId: "openremote_native/tabbar")
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "diagnosticMic":
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: result("granted")
      case .denied: result("denied")
      case .restricted: result("restricted")
      case .notDetermined: result("prompt")
      @unknown default: result("unknown")
      }
    case "logDirectory": result(MainThreadWatchdog.directory.path)
    case "terminalFonts":
      result(UIFont.familyNames.filter { family in
        UIFont.fontNames(forFamilyName: family).contains { name in
          UIFont(name: name, size: 14)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true
        }
      }.sorted())
    case "info":
      let v = ProcessInfo.processInfo.operatingSystemVersion
      result(["os": "ios", "major": v.majorVersion, "minor": v.minorVersion, "build": 0, "glassBarButtons": glassBarButtons])
    case "computerName":
      // The simulator shares the Mac's hostname. Use the mobile device model.
      #if targetEnvironment(simulator)
        result(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.model)
      #else
        result(UIDevice.current.model)
      #endif
    case "deviceDetails":
      let process = ProcessInfo.processInfo
      let v = process.operatingSystemVersion
      var details: [String: Any] = ["osVersion": "iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"]
      #if !targetEnvironment(simulator)
      details["memoryBytes"] = Int64(process.physicalMemory)
      if let gpu = MTLCreateSystemDefaultDevice() { details["gpu"] = gpu.name }
      #endif
      result(details)
    case "setDark", "enableBackdrop", "startDrag":
      // Window backdrops are a desktop feature; ORNativeTabBar tracks app
      // light/dark appearance directly via its own platform view channel.
      result(call.method == "enableBackdrop" ? "none" : nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

final class TabBarFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    TabBarView(frame: frame, viewId: viewId, args: args as? [String: Any] ?? [:], messenger: messenger)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

final class TabBarView: NSObject, FlutterPlatformView, UITabBarDelegate {
  private let container: UIView
  private let tabBar = UITabBar()
  private let channel: FlutterMethodChannel

  init(frame: CGRect, viewId: Int64, args: [String: Any], messenger: FlutterBinaryMessenger) {
    container = UIView(frame: frame)
    container.backgroundColor = .clear
    channel = FlutterMethodChannel(name: "openremote_native/tabbar_\(viewId)", binaryMessenger: messenger)
    super.init()

    tabBar.delegate = self
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(tabBar)
    NSLayoutConstraint.activate([
      tabBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      tabBar.topAnchor.constraint(equalTo: container.topAnchor),
    ])

    setItems(args["items"] as? [[String: Any]] ?? [])
    select(args["index"] as? Int ?? 0)
    if let argb = args["tint"] as? Int { setTint(argb) }
    setDark(args["dark"] as? Bool)

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "setIndex":
        self.select(call.arguments as? Int ?? 0)
        result(nil)
      case "setTint":
        if let argb = call.arguments as? Int { self.setTint(argb) }
        result(nil)
      case "setDark":
        self.setDark(call.arguments as? Bool)
        result(nil)
      case "setItems":
        let current = self.tabBar.selectedItem?.tag ?? 0
        self.setItems(call.arguments as? [[String: Any]] ?? [])
        self.select(current)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { container }

  // Load the same bundled (possibly tree-shaken) font as Flutter. UIKit
  // supplies tint and Liquid Glass selection effects for template images.
  private static let tabFont: CTFont? = {
    let key = FlutterDartProject.lookupKey(forAsset: "assets/CupertinoIcons.ttf", fromPackage: "cupertino_icons")
    guard let path = Bundle.main.path(forResource: key, ofType: nil),
          let provider = CGDataProvider(url: URL(fileURLWithPath: path) as CFURL),
          let font = CGFont(provider) else { return nil }
    return CTFontCreateWithGraphicsFont(font, 24, nil, nil)
  }()

  private static func icon(_ value: Any?) -> UIImage? {
    guard let font = tabFont, let code = value as? Int, let scalar = UniChar(exactly: code) else { return nil }
    var character = scalar
    var glyph: CGGlyph = 0
    guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
          let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
    let bounds = path.boundingBoxOfPath
    return UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { renderer in
      let context = renderer.cgContext
      context.translateBy(x: 14 - bounds.midX, y: 14 + bounds.midY)
      context.scaleBy(x: 1, y: -1)
      context.addPath(path)
      context.fillPath()
    }.withRenderingMode(.alwaysTemplate)
  }

  private func setItems(_ items: [[String: Any]]) {
    tabBar.items = items.enumerated().map { index, item in
      let title = item["label"] as? String ?? ""
      let tab = UITabBarItem(title: title, image: Self.icon(item["icon"]),
                             selectedImage: Self.icon(item["selectedIcon"]))
      tab.tag = index
      return tab
    }
  }

  private func setTint(_ argb: Int) {
    let v = UInt32(truncatingIfNeeded: argb)
    tabBar.tintColor = UIColor(
      red: CGFloat((v >> 16) & 0xFF) / 255,
      green: CGFloat((v >> 8) & 0xFF) / 255,
      blue: CGFloat(v & 0xFF) / 255,
      alpha: CGFloat((v >> 24) & 0xFF) / 255)
  }

  private func setDark(_ dark: Bool?) {
    let style: UIUserInterfaceStyle
    switch dark {
    case true: style = .dark
    case false: style = .light
    case nil: style = .unspecified
    }
    container.overrideUserInterfaceStyle = style
    tabBar.overrideUserInterfaceStyle = style
  }

  private func select(_ index: Int) {
    guard let items = tabBar.items, index >= 0, index < items.count else { return }
    tabBar.selectedItem = items[index]
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    channel.invokeMethod("selected", arguments: item.tag)
  }
}
