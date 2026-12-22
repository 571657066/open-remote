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
import CoreAudio

/// One producer on the playback queue and one AUHAL render callback.
/// Keep at most seven 20 ms stereo packets. The callback never waits for the producer.
final class MicrophonePCM {
  private let lock = NSLock()
  private let capacity = 7 * 960 * 2 * MemoryLayout<Float>.size
  private let storage: UnsafeMutableRawPointer
  private var head = 0
  private var count = 0

  init() { storage = .allocate(byteCount: capacity, alignment: MemoryLayout<Float>.alignment) }
  deinit { storage.deallocate() }

  func append(_ source: UnsafeRawPointer, bytes: Int) {
    lock.lock()
    defer { lock.unlock() }
    guard bytes > 0, bytes <= capacity - count else { return }
    let tail = (head + count) % capacity
    let first = min(bytes, capacity - tail)
    memcpy(storage + tail, source, first)
    if first < bytes { memcpy(storage, source + first, bytes - first) }
    count += bytes
  }

  func render(_ destination: UnsafeMutableRawPointer, bytes: Int) {
    memset(destination, 0, bytes)
    guard lock.try() else { return }
    defer { lock.unlock() }
    let n = min(bytes, count)
    let first = min(n, capacity - head)
    memcpy(destination, storage + head, first)
    if first < n { memcpy(destination + first, storage, n - first) }
    head = (head + n) % capacity
    count -= n
  }
}

/// Start the pinned output before reporting microphone-ready. The first packet
/// may then switch the default input without racing IOProc registration.
final class DeviceAudioOutput {
  private let unit: AudioUnit
  private let device: AudioDeviceID
  private let pcm = MicrophonePCM()

  init(device: AudioDeviceID, format: AVAudioFormat) throws {
    var description = AudioComponentDescription(
      componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
      componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    var instance: AudioUnit?
    guard RemoteMicrophoneDevice.uid(for: device) == RemoteMicrophoneDevice.blackHoleUID,
      let component = AudioComponentFindNext(nil, &description),
      AudioComponentInstanceNew(component, &instance) == noErr, let instance
    else { throw RemoteMediaError.audio }
    self.device = device
    unit = instance
    var off: UInt32 = 0
    var id = device
    var callback = AURenderCallbackStruct(inputProc: { context, _, _, _, _, output in
      guard let output, output.pointee.mNumberBuffers == 1,
        let data = output.pointee.mBuffers.mData else { return kAudio_ParamError }
      let pcm = Unmanaged<MicrophonePCM>.fromOpaque(context).takeUnretainedValue()
      pcm.render(data, bytes: Int(output.pointee.mBuffers.mDataByteSize))
      return noErr
    }, inputProcRefCon: Unmanaged.passUnretained(pcm).toOpaque())
    guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
        &off, 4) == noErr,
      AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
        &id, 4) == noErr,
      AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
        format.streamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr,
      AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
        &callback, UInt32(MemoryLayout.size(ofValue: callback))) == noErr,
      AudioUnitInitialize(unit) == noErr, isPinned, AudioOutputUnitStart(unit) == noErr
    else { throw RemoteMediaError.audio }
  }

  deinit {
    AudioOutputUnitStop(unit)
    AudioUnitUninitialize(unit)
    AudioComponentInstanceDispose(unit)
  }

  private var isPinned: Bool {
    var id = AudioDeviceID(kAudioObjectUnknown)
    var size: UInt32 = 4
    return AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
      0, &id, &size) == noErr && id == device &&
      RemoteMicrophoneDevice.uid(for: id) == RemoteMicrophoneDevice.blackHoleUID
  }

  func enqueue(_ buffer: AVAudioPCMBuffer) throws {
    let source = buffer.audioBufferList.pointee.mBuffers
    guard let data = source.mData, source.mDataByteSize > 0, isPinned else { throw RemoteMediaError.audio }
    pcm.append(data, bytes: Int(source.mDataByteSize))
  }
}

/// CoreAudio can wait on a system privacy request even for output-only AUHAL.
/// Main queue only. Keep the slot until HAL actually returns, including after
/// timeout, so repeated requests cannot strand additional playback threads.
final class MicrophoneStartGate {
  static let shared = MicrophoneStartGate()
  private var opening = false

  func start(
    timeout: DispatchTimeInterval = .milliseconds(1500),
    open: (@escaping (Bool) -> Void) -> Void, completion: @escaping (Bool) -> Void
  ) {
    guard !opening else { completion(false); return }
    opening = true
    var pending: ((Bool) -> Void)? = completion
    let deadline = DispatchWorkItem {
      pending?(false)
      pending = nil
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)
    open { started in
      DispatchQueue.main.async {
        self.opening = false
        deadline.cancel()
        pending?(started)
        pending = nil
      }
    }
  }
}
