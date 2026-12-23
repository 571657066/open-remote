// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AVFoundation
import AudioToolbox
import Foundation
#if os(macOS)
import CoreAudio
#endif

/// Plays the remote host's 48 kHz stereo Opus packets on iOS and macOS.
final class RemoteAudioPlayer {
  #if os(iOS)
  private let queue = DispatchQueue(label: "org.openremote.app.ios.playback")
  #else
  private let queue = DispatchQueue(label: "org.openremote.app.playback")
  #endif
  private lazy var engine = AVAudioEngine()
  private lazy var node = AVAudioPlayerNode()
  private let pcm: AVAudioFormat
  private let opus = AVAudioFormat(settings: [
    AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
  ])!
  private lazy var converter = AVAudioConverter(from: opus, to: pcm)
  private let slots = DispatchSemaphore(value: 7)
  private var active = false
  private var muted = false

  #if os(macOS)
  private let device: AudioDeviceID?
  private let onDeviceLost: (() -> Void)?
  private var deviceOutput: DeviceAudioOutput?

  init(device: AudioDeviceID? = nil, onDeviceLost: (() -> Void)? = nil) {
    self.device = device
    self.onDeviceLost = onDeviceLost
    pcm = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: device != nil)!
  }
  #else
  init() {
    pcm = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
  }
  #endif

  func setMuted(_ value: Bool) {
    queue.async {
      self.muted = value
      #if os(macOS)
      if self.device == nil { self.node.volume = value ? 0 : 1 }
      #else
      self.node.volume = value ? 0 : 1
      #endif
    }
  }

  func start(completion: ((Bool) -> Void)? = nil) {
    queue.async {
      guard !self.active else {
        completion?(true)
        return
      }
      do {
        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? audioSession.setActive(true)
        #endif
        #if os(macOS)
        if let device = self.device {
          self.deviceOutput = try DeviceAudioOutput(device: device, format: self.pcm)
        } else {
          if self.node.engine == nil {
            self.engine.attach(self.node)
            self.engine.connect(self.node, to: self.engine.mainMixerNode, format: self.pcm)
          }
          self.node.volume = self.muted ? 0 : 1
          try self.engine.start()
          self.node.play()
        }
        #else
        if self.node.engine == nil {
          self.engine.attach(self.node)
          self.engine.connect(self.node, to: self.engine.mainMixerNode, format: self.pcm)
        }
        self.node.volume = self.muted ? 0 : 1
        try self.engine.start()
        self.node.play()
        #endif
        self.active = true
      } catch {
        #if os(macOS)
        if self.device == nil { self.engine.stop() }
        #else
        self.active = false
        #endif
      }
      completion?(self.active)
    }
  }

  func stop() {
    queue.async { self.stopPlayback() }
  }

  private func stopPlayback() {
    guard active else { return }
    active = false
    #if os(macOS)
    if device != nil {
      deviceOutput = nil
      return
    }
    #endif
    node.stop()
    engine.stop()
  }

  func decode(_ data: Data) {
    guard !data.isEmpty, data.count <= 2048, slots.wait(timeout: .now()) == .success else { return }
    queue.async {
      guard self.active, !self.muted, let converter = self.converter,
        let out = AVAudioPCMBuffer(pcmFormat: self.pcm, frameCapacity: 5760)
      else {
        self.slots.signal()
        return
      }
      let packet = AVAudioCompressedBuffer(format: self.opus, packetCapacity: 1, maximumPacketSize: data.count)
      data.copyBytes(to: packet.data.assumingMemoryBound(to: UInt8.self), count: data.count)
      packet.byteLength = UInt32(data.count)
      packet.packetCount = 1
      packet.packetDescriptions?[0] = AudioStreamPacketDescription(
        mStartOffset: 0, mVariableFramesInPacket: 960, mDataByteSize: UInt32(data.count))
      var available = true
      var conversionError: NSError?
      let result = converter.convert(to: out, error: &conversionError) { _, status in
        if available {
          available = false
          status.pointee = .haveData
          return packet
        }
        status.pointee = .noDataNow
        return nil
      }
      guard result != .error, out.frameLength > 0 else {
        self.slots.signal()
        return
      }
      #if os(macOS)
      if let output = self.deviceOutput {
        defer { self.slots.signal() }
        do {
          try output.enqueue(out)
        } catch {
          self.stopPlayback()
          self.onDeviceLost?()
        }
        return
      }
      #endif
      self.node.scheduleBuffer(out) { [slots = self.slots] in slots.signal() }
    }
  }
}
