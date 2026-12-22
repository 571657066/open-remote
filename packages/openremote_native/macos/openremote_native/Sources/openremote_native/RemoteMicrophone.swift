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

import AppKit
import AVFoundation
import CoreAudio
import CryptoKit
import Foundation

final class RemoteMicrophoneCapture {
  private let engine = AVAudioEngine()
  private var installed = false
  private var observer: NSObjectProtocol?

  func start(device: AudioDeviceID?, output: @escaping (Data) -> Void, onDeviceLost: @escaping () -> Void) throws {
    let input = engine.inputNode
    if let device { try input.auAudioUnit.setDeviceID(device) }
    let source = input.outputFormat(forBus: 0)
    guard source.sampleRate > 0, source.channelCount > 0,
      let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: min(source.channelCount, 2))
    else { throw RemoteMediaError.audio }
    let encoder = try OpusEncoder(bitRate: 48_000, output: output)
    let converter = source == format ? nil : AVAudioConverter(from: source, to: format)
    if source != format && converter == nil { throw RemoteMediaError.audio }
    converter?.primeMethod = .none
    if source.channelCount > 2 { converter?.channelMap = [0, 1] }
    input.installTap(onBus: 0, bufferSize: 960, format: nil) { buffer, _ in
      guard let converter else {
        encoder.consume(buffer)
        return
      }
      let capacity = ceil(Double(buffer.frameLength) * format.sampleRate / source.sampleRate) + 64
      guard capacity < 32_768,
        let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity))
      else { return }
      var supplied = false
      let status = converter.convert(to: pcm, error: nil) { _, request in
        request.pointee = supplied ? .noDataNow : .haveData
        defer { supplied = true }
        return supplied ? nil : buffer
      }
      if status != .error { encoder.consume(pcm) }
    }
    installed = true
    do {
      try engine.start()
      if let device, input.auAudioUnit.deviceID != device { throw RemoteMediaError.audio }
    } catch {
      stop()
      throw error
    }
    observer = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { _ in onDeviceLost() }
  }

  func stop() {
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    if installed {
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      installed = false
    }
  }

  deinit { stop() }
}

enum RemoteMicrophoneDevice {
  static let blackHoleUID = "BlackHole2ch_UID"
  private static let systemObject = AudioObjectID(kAudioObjectSystemObject)

  static func blackHole() -> AudioDeviceID? { inputID(for: blackHoleUID) }

  static func uid(for device: AudioDeviceID) -> String? {
    string(device, kAudioDevicePropertyDeviceUID)
  }

  static func defaultInputUID() -> String? {
    var property = defaultInputProperty
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(systemObject, &property, 0, nil, &size, &device) == noErr,
      device != kAudioObjectUnknown else { return nil }
    return string(device, kAudioDevicePropertyDeviceUID)
  }

  static func setDefaultInput(_ uid: String) -> Bool {
    guard var device = inputID(for: uid) else { return false }
    var property = defaultInputProperty
    return AudioObjectSetPropertyData(
      systemObject, &property, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &device) == noErr
  }

  private static var defaultInputProperty: AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultInputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  }

  static func inputID(for uid: String) -> AudioDeviceID? {
    guard let device = id(for: uid), hasInput(device) else { return nil }
    return device
  }

  private static func id(for value: String) -> AudioDeviceID? {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var uid = Unmanaged.passRetained(value as CFString)
    defer { uid.release() }
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(
      systemObject, &property, UInt32(MemoryLayout.size(ofValue: uid)), &uid, &size, &device)
    return status == noErr && device != kAudioObjectUnknown ? device : nil
  }

  static func inputs() -> [[String: String]] {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    let stride = MemoryLayout<AudioDeviceID>.stride
    guard AudioObjectGetPropertyDataSize(systemObject, &property, 0, nil, &size) == noErr,
      size >= UInt32(stride) else { return [] }
    var devices = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / stride)
    let status = devices.withUnsafeMutableBytes { buffer in
      AudioObjectGetPropertyData(systemObject, &property, 0, nil, &size, buffer.baseAddress!)
    }
    guard status == noErr else { return [] }
    return devices.prefix(Int(size) / stride).compactMap { device -> [String: String]? in
      guard hasInput(device), let uid = string(device, kAudioDevicePropertyDeviceUID),
        let name = string(device, kAudioObjectPropertyName) else { return nil }
      return ["uid": uid, "name": name]
    }.sorted { ($0["name"] ?? "").localizedStandardCompare($1["name"] ?? "") == .orderedAscending }
  }

  private static func hasInput(_ device: AudioDeviceID) -> Bool {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    return AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr && size > 0
  }

  private static func string(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
    var property = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
  }
}

@MainActor
enum RemoteMicrophoneSetup {
  enum Failure: String, Error {
    case installFailed = "virtual-device-install-failed"
    case cancelled = "virtual-device-install-cancelled"
    case restartRequired = "virtual-device-restart-required"
  }

  private static let packageName = "BlackHole2ch-0.7.1.pkg"
  private static let packageHash = "57b540f27a3e29c37e310e01bee0fdfab76733087e47f997ef9dccf851400dcf"
  private static let packageLimit = 1_048_576
  private static let driver = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/BlackHole2ch.driver")

  private static var driverOnDisk: Bool {
    Bundle(url: driver)?.bundleIdentifier == "audio.existential.BlackHole2ch"
  }

  static var issue: String? {
    if RemoteMicrophoneDevice.blackHole() != nil { return nil }
    return driverOnDisk ? Failure.restartRequired.rawValue : "no-virtual-device"
  }

  static func prepare() async throws -> AudioDeviceID {
    if let device = RemoteMicrophoneDevice.blackHole() { return device }
    if driverOnDisk { throw Failure.restartRequired }

    let deadline = ProcessInfo.processInfo.systemUptime + 120
    let package = try await verifiedPackage()
    try Task.checkCancellation()
    let installer = try await NSWorkspace.shared.open(
      [package], withApplicationAt: URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app"),
      configuration: NSWorkspace.OpenConfiguration())

    // Let Installer handle approval. Continue only once Core Audio sees the device.
    var installedAt: TimeInterval?
    while ProcessInfo.processInfo.systemUptime < deadline {
      try Task.checkCancellation()
      if let device = RemoteMicrophoneDevice.blackHole() { return device }
      let now = ProcessInfo.processInfo.systemUptime
      if driverOnDisk {
        if let installedAt, now - installedAt >= 4 { throw Failure.restartRequired }
        if installedAt == nil { installedAt = now }
      } else if installer.isTerminated {
        throw Failure.cancelled
      }
      try await Task.sleep(nanoseconds: 750_000_000)
    }
    throw driverOnDisk ? Failure.restartRequired : Failure.cancelled
  }

  private static func verifiedPackage() async throws -> URL {
    let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true)
    let folder = caches.appendingPathComponent("OpenRemote/VirtualMicrophone", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let package = folder.appendingPathComponent(packageName)
    if verifiedData(at: package) != nil { return package }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 25
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let url = URL(string: "https://existential.audio/downloads/\(packageName)")!
    let (download, response) = try await session.download(from: url)
    defer { try? FileManager.default.removeItem(at: download) }
    guard (response as? HTTPURLResponse)?.statusCode == 200, let data = verifiedData(at: download)
    else { throw Failure.installFailed }
    try data.write(to: package, options: .atomic)
    return package
  }

  private static func verifiedData(at url: URL) -> Data? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      (1...packageLimit).contains(size), let data = try? Data(contentsOf: url),
      data.count == size else { return nil }
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return digest == packageHash ? data : nil
  }
}
