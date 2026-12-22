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
import openremote_native

@main
class AppDelegate: FlutterAppDelegate, NSWindowDelegate {
  private let preferences = MacAppPreferences()
  private var channel: FlutterMethodChannel?
  private var statusItem: NSStatusItem?
  private var showItem: NSMenuItem?
  private var settingsItem: NSMenuItem?
  private var aboutItem: NSMenuItem?
  private var quitItem: NSMenuItem?
  private var chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
  private var incomingRequest = false
  private var terminalPeers = ""
  private var hideAfterFullScreen = false
  private var confirmingQuit = false
  private var updateQuitRequested = false
  private var quitting = false
  private var awaitingDartQuit = false
  private var quitDeadline: TimeInterval = 0

  override func applicationDidFinishLaunching(_ notification: Notification) {
    mainFlutterWindow?.delegate = self
    installStatusItem()
    updateAppChrome()
    preferences.start()
    super.applicationDidFinishLaunching(notification)
  }

  func attach(to controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "openremote/macos_app", binaryMessenger: controller.engine.binaryMessenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      switch call.method {
      case "preferences", "setCloseAction", "setWakeMode", "setLaunchAtLogin", "openLoginItems",
        "setPauseAWDL", "removeAWDLHelper":
        guard !self.quitting else {
          return result(FlutterError(code: "app_quitting", message: nil, details: nil))
        }
        self.preferences.handle(call, result: result)
      case "setLanguage":
        self.chinese = call.arguments as? String == "zh"
        self.updateStatusItem()
        self.updateAppChrome()
        result(nil)
      case "terminalPeers":
        self.terminalPeers = call.arguments as? String ?? ""
        self.updateStatusItem()
        result(nil)
      case "setIncomingRequest":
        self.incomingRequest = call.arguments as? Bool == true
        self.updateStatusItem()
        result(nil)
      case "showIncomingRequest", "showMainWindow":
        if !self.quitting { self.showMainWindow() }
        result(nil)
      case "quitForUpdate":
        self.updateQuitRequested = true
        result(nil)
        DispatchQueue.main.async { NSApp.terminate(nil) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if mainFlutterWindow?.isVisible == false {
      showMainWindow()
      return false
    }
    return true
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard sender === mainFlutterWindow, !quitting else { return true }
    if preferences.closeQuits {
      perform(#selector(quitFromMenu), with: nil, afterDelay: 0, inModes: [.common])
    } else if sender.styleMask.contains(.fullScreen) {
      if !hideAfterFullScreen {
        hideAfterFullScreen = true
        sender.toggleFullScreen(nil)
      }
    } else {
      sender.orderOut(nil)
    }
    return false
  }

  func windowDidExitFullScreen(_ notification: Notification) {
    if hideAfterFullScreen, let window = notification.object as? NSWindow, window === mainFlutterWindow {
      hideAfterFullScreen = false
      window.orderOut(nil)
    }
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitting { return .terminateLater }
    if confirmingQuit { return .terminateCancel }
    if !updateQuitRequested && (OpenRemoteNativePlugin.hasActiveRemoteSessions || incomingRequest) {
      confirmingQuit = true
      sender.activate(ignoringOtherApps: true)
      let alert = NSAlert()
      alert.messageText = chinese ? "退出\(appName)？" : "Quit \(appName)?"
      alert.informativeText = chinese
        ? "退出将结束本机的远程会话和待确认的请求。"
        : "Quitting ends this Mac’s remote sessions and pending requests."
      alert.addButton(withTitle: chinese ? "取消" : "Cancel")
      alert.addButton(withTitle: quitTitle)
      let response = alert.runModal()
      confirmingQuit = false
      if response != .alertSecondButtonReturn { return .terminateCancel }
    }

    updateQuitRequested = false
    quitting = true
    preferences.stop()
    OpenRemoteNativePlugin.stopRemoteSessionsForQuit()
    awaitingDartQuit = channel != nil
    channel?.invokeMethod("prepareToQuit", arguments: nil) { [weak self] _ in
      self?.awaitingDartQuit = false
    }
    quitDeadline = ProcessInfo.processInfo.systemUptime + 2.5
    // AppKit can wait for the reply in its modal run loop.
    let timer = Timer(
      timeInterval: 0.05, target: self, selector: #selector(pollQuit(_:)), userInfo: nil, repeats: true)
    RunLoop.main.add(timer, forMode: .common)
    RunLoop.main.add(timer, forMode: .modalPanel)
    return .terminateLater
  }

  @objc private func pollQuit(_ timer: Timer) {
    if (!awaitingDartQuit && !OpenRemoteNativePlugin.hasRemoteSessionsToClose)
      || ProcessInfo.processInfo.systemUptime >= quitDeadline {
      timer.invalidate()
      NSApp.reply(toApplicationShouldTerminate: true)
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  private var appName: String { chinese ? "开源远控" : "Open Remote" }
  private var quitTitle: String { chinese ? "退出" : "Quit" }

  private func updateAppChrome() {
    mainFlutterWindow?.title = appName
    if let appMenu = NSApp.mainMenu?.items.first?.submenu {
      appMenu.title = appName
      for item in appMenu.items {
        switch item.action {
        case #selector(openAboutFromMenu(_:)):
          item.title = chinese ? "关于\(appName)" : "About \(appName)"
        case #selector(openSettingsFromMenu(_:)):
          item.title = chinese ? "设置…" : "Settings…"
        case #selector(NSApplication.hide(_:)):
          item.title = chinese ? "隐藏\(appName)" : "Hide \(appName)"
        case #selector(NSApplication.terminate(_:)):
          item.title = chinese ? "退出\(appName)" : "Quit \(appName)"
        default:
          break
        }
      }
    }
  }

  private func installStatusItem() {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    let show = NSMenuItem(title: "", action: #selector(showMainWindow), keyEquivalent: "")
    show.target = self
    let settings = NSMenuItem(title: "", action: #selector(openSettingsFromMenu(_:)), keyEquivalent: "")
    settings.target = self
    let about = NSMenuItem(title: "", action: #selector(openAboutFromMenu(_:)), keyEquivalent: "")
    about.target = self
    let quit = NSMenuItem(title: "", action: #selector(quitFromMenu), keyEquivalent: "q")
    quit.target = self
    menu.addItem(show)
    menu.addItem(.separator())
    menu.addItem(settings)
    menu.addItem(about)
    menu.addItem(.separator())
    menu.addItem(quit)
    status.menu = menu
    statusItem = status
    showItem = show
    settingsItem = settings
    aboutItem = about
    quitItem = quit
    updateStatusItem()
  }

  private func updateStatusItem() {
    let show = chinese ? "显示主界面" : "Show Main Window"
    let pending = chinese ? "有远程请求待确认" : "Remote request awaiting approval"
    let terminalLabel = chinese ? "终端" : "Terminal"
    let label = incomingRequest ? pending : appName
    let mark = incomingRequest ? "MenuBarMarkPending" : "MenuBarMark"
    let fallback = incomingRequest ? "exclamationmark.circle.fill" : "display"
    let image = NSImage(named: NSImage.Name(mark)) ??
      NSImage(systemSymbolName: fallback, accessibilityDescription: label)
    image?.isTemplate = true
    statusItem?.button?.image = image
    statusItem?.button?.setAccessibilityLabel(label)
    statusItem?.button?.toolTip = !terminalPeers.isEmpty
      ? "\(appName) · \(terminalLabel) · " + terminalPeers
      : incomingRequest ? "\(appName) · \(pending)" : appName
    showItem?.title = show
    settingsItem?.title = chinese ? "设置…" : "Settings…"
    aboutItem?.title = chinese ? "关于\(appName)" : "About \(appName)"
    quitItem?.title = quitTitle
  }

  @objc func openSettingsFromMenu(_ sender: Any?) {
    guard !quitting else { return }
    showMainWindow()
    channel?.invokeMethod("openSettings", arguments: nil)
  }

  @objc func openAboutFromMenu(_ sender: Any?) {
    guard !quitting else { return }
    showMainWindow()
    channel?.invokeMethod("openAbout", arguments: nil)
  }

  @objc private func showMainWindow() {
    guard let window = mainFlutterWindow else { return }
    hideAfterFullScreen = false
    NSApp.unhide(nil)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  @objc private func quitFromMenu() { NSApp.terminate(nil) }
}
