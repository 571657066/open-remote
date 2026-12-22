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

import FlutterMacOS
import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import ServiceManagement
import openremote_native

/// Mac-only preferences owned by the process that applies them.
final class MacAppPreferences {
  private enum CloseAction: String { case hide, quit }
  private enum WakeMode: String { case system, pluggedIn, always }

  private let defaults = UserDefaults.standard
  private let closeKey = "openremote.mac.closeAction"
  private let wakeKey = "openremote.mac.wakeMode"
  private var powerSource: CFRunLoopSource?
  private var assertion: IOPMAssertionID = 0

  private var closeAction: CloseAction {
    defaults.string(forKey: closeKey).flatMap(CloseAction.init(rawValue:)) ?? .hide
  }

  private var wakeMode: WakeMode {
    defaults.string(forKey: wakeKey).flatMap(WakeMode.init(rawValue:)) ?? .system
  }

  var closeQuits: Bool { closeAction == .quit }

  func start() {
    if !apply(wakeMode) {
      NSLog("Open Remote could not apply its saved keep-awake preference")
    }
  }

  func stop() {
    stopPowerMonitoring()
    releaseAssertion()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "preferences":
      break
    case "setCloseAction":
      guard let raw = call.arguments as? String, let action = CloseAction(rawValue: raw) else {
        return result(FlutterError(code: "invalid_preference", message: nil, details: nil))
      }
      defaults.set(action.rawValue, forKey: closeKey)
    case "setWakeMode":
      guard let raw = call.arguments as? String, let mode = WakeMode(rawValue: raw) else {
        return result(FlutterError(code: "invalid_preference", message: nil, details: nil))
      }
      guard apply(mode) else {
        _ = apply(wakeMode)
        return result(FlutterError(code: "keep_awake_failed", message: nil, details: nil))
      }
      defaults.set(mode.rawValue, forKey: wakeKey)
    case "setLaunchAtLogin":
      guard #available(macOS 13.0, *), let enabled = call.arguments as? Bool else {
        return result(FlutterError(code: "login_item_unavailable", message: nil, details: nil))
      }
      let service = SMAppService.mainApp
      do {
        switch (enabled, service.status) {
        case (true, .enabled):
          break
        case (true, .requiresApproval):
          SMAppService.openSystemSettingsLoginItems()
        case (true, _):
          try service.register()
        case (false, .notRegistered), (false, .notFound):
          break
        case (false, _):
          try service.unregister()
        }
      } catch {
        // macOS can report a registration error while awaiting approval.
        if enabled && service.status == .requiresApproval {
          SMAppService.openSystemSettingsLoginItems()
        } else {
          return result(FlutterError(
            code: "login_item_failed", message: error.localizedDescription, details: nil))
        }
      }
    case "openLoginItems":
      if #available(macOS 13.0, *) { SMAppService.openSystemSettingsLoginItems() }
    case "setPauseAWDL", "removeAWDLHelper":
      guard let args = call.arguments as? [String: Any], let prompt = args["prompt"] as? String else {
        return result(FlutterError(code: "invalid_preference", message: nil, details: nil))
      }
      let removing = call.method == "removeAWDLHelper"
      OpenRemoteNativePlugin.configureAWDL(enabled: !removing && args["enabled"] as? Bool == true,
        removing: removing, prompt: prompt) { outcome in
        switch outcome {
        case .success: result(self.snapshot())
        case .failure: result(FlutterError(code: "awdl_helper_failed", message: nil, details: nil))
        }
      }
      return
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(snapshot())
  }

  private func snapshot() -> [String: Any] {
    var values = OpenRemoteNativePlugin.awdlPreferences
    values["closeAction"] = closeAction.rawValue
    values["wakeMode"] = wakeMode.rawValue
    values["loginStatus"] = loginStatus
    return values
  }

  private var loginStatus: String {
    guard #available(macOS 13.0, *) else { return "unsupported" }
    switch SMAppService.mainApp.status {
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notRegistered: return "disabled"
    case .notFound: return "unavailable"
    @unknown default: return "unavailable"
    }
  }

  private func apply(_ mode: WakeMode) -> Bool {
    if mode == .pluggedIn {
      if powerSource == nil {
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
          guard let context else { return }
          let preferences = Unmanaged<MacAppPreferences>.fromOpaque(context).takeUnretainedValue()
          _ = preferences.updateAssertion(for: .pluggedIn)
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSource = source
      }
    } else {
      stopPowerMonitoring()
    }
    return updateAssertion(for: mode)
  }

  private func updateAssertion(for mode: WakeMode) -> Bool {
    let onAC: Bool
    if mode == .pluggedIn, let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
      onAC = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSACPowerValue
    } else {
      onAC = false
    }
    guard mode == .always || onAC else {
      releaseAssertion()
      return true
    }
    if assertion != 0 { return true }
    return IOPMAssertionCreateWithName(
      kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
      "Open Remote is keeping this Mac available" as CFString, &assertion) == kIOReturnSuccess
  }

  private func stopPowerMonitoring() {
    if let powerSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes)
      self.powerSource = nil
    }
  }

  private func releaseAssertion() {
    if assertion != 0 { IOPMAssertionRelease(assertion) }
    assertion = 0
  }
}
