// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import AVFoundation
import AudioToolbox
import Foundation

/// Capture stays active only while the remote microphone channel is granted.
final class RemoteMicrophone {
  private enum Failure: Error { case unavailable }
  private let engine = AVAudioEngine()
  private let queue = DispatchQueue(label: "org.openremote.microphone", qos: .userInitiated)
  private let slots = DispatchSemaphore(value: 3)
  private var converter: AVAudioConverter?
  private var installed = false

  func start(packet: @escaping (Data) -> Void, failure: @escaping () -> Void) throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
    try session.setActive(true)
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.channelCount > 0, format.sampleRate > 0,
      let opus = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1]),
      let converter = AVAudioConverter(from: format, to: opus)
    else { throw Failure.unavailable }
    converter.bitRate = 40_000
    queue.sync { self.converter = converter }
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) { [weak self] buffer, _ in
      guard let self, self.slots.wait(timeout: .now()) == .success else { return }
      guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
        self.slots.signal()
        return
      }
      copy.frameLength = buffer.frameLength
      let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
      let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
      for index in source.indices {
        if let from = source[index].mData, let to = destination[index].mData {
          memcpy(to, from, Int(source[index].mDataByteSize))
        }
      }
      self.queue.async {
        defer { self.slots.signal() }
        guard let converter = self.converter else { return }
        let out = AVAudioCompressedBuffer(format: opus, packetCapacity: 8, maximumPacketSize: 1275)
        var first = true
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
          defer { first = false }
          inputStatus.pointee = first ? .haveData : .noDataNow
          return first ? copy : nil
        }
        if status == .error {
          self.converter = nil
          DispatchQueue.main.async(execute: failure)
          return
        }
        guard let packets = out.packetDescriptions else { return }
        for index in 0..<Int(out.packetCount) {
          let size = Int(packets[index].mDataByteSize)
          let offset = Int(packets[index].mStartOffset)
          if size > 0 && size <= 1275 && offset >= 0 && offset + size <= Int(out.byteLength) {
            packet(Data(bytes: out.data.advanced(by: offset), count: size))
          }
        }
      }
    }
    installed = true
    do { try engine.start() } catch { stop(); throw error }
  }

  func stop() {
    if installed {
      engine.inputNode.removeTap(onBus: 0)
      installed = false
    }
    engine.stop()
    queue.sync { self.converter = nil }
  }
}
