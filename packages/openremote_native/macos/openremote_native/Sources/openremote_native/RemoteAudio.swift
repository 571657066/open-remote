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
import CoreMedia
import CoreAudio
import Foundation

/// System sound → 20 ms Opus packets (48 kHz stereo).
final class OpusEncoder {
  private let format: AVAudioFormat
  private let outputFormat: AVAudioFormat
  private let converter: AVAudioConverter
  private let packetInput: AVAudioPCMBuffer
  private let output: (Data) -> Void
  private var used = 0
  private let framesPerPacket = 960

  init(bitRate: Int = 96_000, output: @escaping (Data) -> Void) throws {
    guard let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
      let target = AVAudioFormat(settings: [
        AVFormatIDKey: kAudioFormatOpus, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
      ]),
      let bridge = AVAudioConverter(from: input, to: target),
      let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 960)
    else { throw RemoteMediaError.audio }
    format = input
    outputFormat = target
    converter = bridge
    packetInput = buffer
    converter.bitRate = bitRate
    converter.primeMethod = .none
    self.output = output
  }

  func consume(_ sample: CMSampleBuffer) {
    let frames = CMSampleBufferGetNumSamples(sample)
    guard frames > 0, frames < 8192, let description = CMSampleBufferGetFormatDescription(sample) else { return }
    let sourceFormat = AVAudioFormat(cmAudioFormatDescription: description)
    guard sourceFormat.commonFormat == .pcmFormatFloat32, sourceFormat.sampleRate == format.sampleRate,
      sourceFormat.channelCount <= 2,
      let buffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(frames))
    else { return }
    buffer.frameLength = AVAudioFrameCount(frames)
    guard
      CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr
    else { return }
    consume(buffer)
  }

  func consume(_ buffer: AVAudioPCMBuffer) {
    guard let input = buffer.floatChannelData, let packet = packetInput.floatChannelData else { return }
    let channels = Int(buffer.format.channelCount)
    guard (1...2).contains(channels) else { return }
    var read = 0
    let total = Int(buffer.frameLength)
    while read < total {
      let amount = min(framesPerPacket - used, total - read)
      for lane in 0..<2 {
        if buffer.format.isInterleaved {
          for i in 0..<amount { packet[lane][used + i] = input[0][(read + i) * channels + min(lane, channels - 1)] }
        } else {
          packet[lane].advanced(by: used).update(from: input[min(lane, channels - 1)].advanced(by: read), count: amount)
        }
      }
      used += amount
      read += amount
      if used == framesPerPacket {
        packetInput.frameLength = AVAudioFrameCount(framesPerPacket)
        encodePacket()
        used = 0
      }
    }
  }

  private func encodePacket() {
    let encoded = AVAudioCompressedBuffer(
      format: outputFormat, packetCapacity: 1, maximumPacketSize: converter.maximumOutputPacketSize)
    var supplied = false
    var error: NSError?
    let status = converter.convert(to: encoded, error: &error) { _, request in
      if supplied {
        request.pointee = .noDataNow
        return nil
      }
      supplied = true
      request.pointee = .haveData
      return self.packetInput
    }
    if status != .error, encoded.packetCount == 1, encoded.byteLength > 0 {
      output(Data(bytes: encoded.data, count: Int(encoded.byteLength)))
    }
  }
}
