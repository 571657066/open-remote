// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
