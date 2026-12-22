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
