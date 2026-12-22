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
import Foundation

/// `openremote_native/remote` on iOS: outgoing remote viewer sessions backed by
/// the in-process `OpenRemoteViewerCore` Go library and VideoToolbox decoding.
final class RemoteChannel {
  private let channel: FlutterMethodChannel
  private let filesChannel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private var viewers: [String: RemoteViewerSession] = [:]
  private var files: [String: RemoteFiles] = [:]

  init(registrar: FlutterPluginRegistrar) {
    channel = FlutterMethodChannel(name: "openremote_native/remote", binaryMessenger: registrar.messenger())
    filesChannel = FlutterMethodChannel(name: "openremote_native/files", binaryMessenger: registrar.messenger())
    textures = registrar.textures()
    registrar.register(HDRViewFactory { [weak self] id in self?.viewers[id]?.hdrVideo }, withId: "openremote_native/hdr")
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    filesChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      self.handle(call, result: result)
    }
  }

  private func error(_ code: String, _ message: String? = nil) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = args["id"] as? String ?? ""
    switch call.method {
    case "unlockVaultBiometrics", "unlockVaultWrite", "unlockVaultRead", "unlockVaultDelete":
      UnlockVault.handle(call.method, args) { result($0) }
    case "available":
      result(["helper": true, "host": false])

    case "filesStart":
      guard !id.isEmpty, files[id] == nil, let server = args["server"] as? String else { return result(error("invalid_request")) }
      do {
        files[id] = try RemoteFiles(server: server, terminal: args["terminal"] as? Bool == true) { [weak self] body in
          guard let self else { return }
          if body == nil { self.files[id] = nil }
          var event: [String: Any] = ["id": id]
          event["body"] = body
          self.filesChannel.invokeMethod("filesEvent", arguments: event)
        }
        result(nil)
      } catch {
        result(self.error("files_start_failed"))
      }
    case "filesSend":
      if let body = args["body"] as? String { files[id]?.send(body) }
      result(nil)
    case "filesStop":
      files.removeValue(forKey: id)?.stop()
      result(nil)

    case "viewerStart":
      let target = args["target"] as? String ?? ""
      let assistTarget = args["assistTarget"] as? String ?? ""
      guard let server = args["server"] as? String, let token = args["token"] as? String,
        let source = args["source"] as? String, (!target.isEmpty || !assistTarget.isEmpty)
      else { return result(error("invalid_request")) }
      let sessionID = UUID().uuidString
      do {
        let session = try RemoteViewerSession(
          registry: textures, server: server, token: token, source: source, target: target,
          displayID: args["displayId"] as? String ?? "",
          assistTarget: assistTarget, verifyCode: args["verifyCode"] as? String ?? "",
          useFavoriteCode: args["useFavoriteCode"] as? Bool == true,
          saveFavoriteCode: args["saveFavoriteCode"] as? Bool == true,
          mode: args["mode"] as? String ?? "control", profile: args["profile"] as? String ?? "high", relayOnly: args["relayOnly"] as? Bool == true,
          observeStartup: args["observeStartup"] as? Bool == true,
          observeStreamHealth: args["observeStreamHealth"] as? Bool == true
        ) { [weak self] event in
          guard let self else { return }
          if event["kind"] as? String == "ended" { self.viewers[sessionID] = nil }
          self.channel.invokeMethod("viewerEvent", arguments: ["id": sessionID, "event": event])
        }
        viewers[sessionID] = session
        result(["id": sessionID, "textureId": session.texture.textureId])
      } catch {
        result(self.error("start_failed"))
      }

    case "viewerSmooth":
      viewers[id]?.setSmooth(args["on"] as? Bool == true)
      result(nil)
    case "viewerInput":
      if let input = args["input"] as? [String: Any] { viewers[id]?.input(input) }
      result(nil)
    case "viewerClipboard":
      if let clip = args["clip"] as? [String: Any] { viewers[id]?.clipboard(clip) }
      result(nil)
    case "localClipboardRevision":
      result(RemoteClipboard.revision)
    case "localClipboardRead":
      result(RemoteClipboard.read())
    case "localClipboardWrite":
      result(RemoteClipboard.write(args))
    case "viewerLaunch":
      if let request = args["requestId"] as? String, let appID = args["appId"] as? String {
        viewers[id]?.launchApp(request, appID)
      }
      result(nil)
    case "viewerQuality":
      if let command = args["command"] as? [String: Any] { viewers[id]?.quality(command) }
      result(nil)
    case "viewerMicrophone":
      guard let viewer = viewers[id] else { return result(error("no_session")) }
      viewer.setMicrophone(args["enabled"] as? Bool == true)
      result(nil)
    case "viewerPictureInPicture":
      guard let viewer = viewers[id] else { return result(false) }
      let rect = args["rect"] as? [String: Double]
      let position = rect.map { CGRect(x: $0["x"] ?? 0, y: $0["y"] ?? 0, width: $0["width"] ?? 0, height: $0["height"] ?? 0) }
      DispatchQueue.main.async { viewer.enterPictureInPicture(position: position) { result($0) } }
    case "viewerScreenshot":
      guard let viewer = viewers[id] else { return result(error("no_session")) }
      let slot = (args["slot"] as? NSNumber)?.intValue ?? 0
      if slot > 0 {
        viewer.windowScreenshot(slot: slot) { frame in
          guard let frame else { return result(self.error("no_frame")) }
          result(["png": FlutterStandardTypedData(bytes: frame.0), "width": frame.1, "height": frame.2])
        }
      } else {
        viewer.screenshot { frame in
          guard let frame else { return result(self.error("no_frame")) }
          result(["png": FlutterStandardTypedData(bytes: frame.0), "width": frame.1, "height": frame.2])
        }
      }
    case "viewerWindowFrames":
      result([])
    case "viewerMute":
      viewers[id]?.setMuted(args["muted"] as? Bool == true)
      result(nil)
    case "viewerStop":
      viewers[id]?.stop()
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
