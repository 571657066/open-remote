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

import Foundation
import Network
#if os(macOS)
import AppKit
#else
import UIKit
import OpenRemoteViewerCore
#endif

// All state except the one-time installation is owned by the utility queue.
// Only one ping may be outstanding, including during a permanent freeze.
final class MainThreadWatchdog: @unchecked Sendable {
  static let shared = MainThreadWatchdog()
  private let queue = DispatchQueue(label: "org.openremote.watchdog", qos: .utility)
  private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.openremote.pulse", qos: .utility))
  private let thread = mach_thread_self()
  private let network = NWPathMonitor()
  private var screenCount = 0
  private var started = false
  private var paused = false
  private var sent: UInt64?
  private var warned = false
  private var sampled = false
  private var last: UInt64 = 0
  private let origin = DispatchTime.now().uptimeNanoseconds
  private var now: UInt64 { (DispatchTime.now().uptimeNanoseconds - origin) / 1_000_000 }

  static let directory: URL = {
    let fm = FileManager.default
    #if os(macOS)
    let url = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OpenRemote")
    #else
    var url = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("OpenRemote/logs")
    #endif
    try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    #if os(iOS)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
    #endif
    return url
  }()

  func start() {
    guard !started else { return }
    started = true
    #if os(macOS)
    let center = NSWorkspace.shared.notificationCenter
    let sleep = NSWorkspace.willSleepNotification, wake = NSWorkspace.didWakeNotification
    #else
    Self.directory.path.withCString { openremote_log_start($0) }
    let center = NotificationCenter.default
    let sleep = UIApplication.didEnterBackgroundNotification, wake = UIApplication.willEnterForegroundNotification
    #endif
    for name in [sleep, wake] {
      _ = center.addObserver(forName: name, object: nil, queue: nil) { [self] note in
        let off = note.name == sleep
        queue.async {
          self.paused = off
          self.sent = nil
          #if os(macOS)
          self.record("power_change", 0, ["state": off ? "sleep" : "wake"])
          #else
          self.record("power_change", 0, ["state": off ? "background" : "foreground"])
          #endif
        }
      }
    }
    network.pathUpdateHandler = { [weak self] path in
      let state = path.status != .satisfied ? "offline" : (path.usesInterfaceType(.wifi) ? "wifi" : "online")
      self?.record("network_change", 0, ["state":state])
    }
    network.start(queue: queue)
    let notifications = NotificationCenter.default
    for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
      _ = notifications.addObserver(forName: name, object: nil, queue: nil) { [self] _ in
        queue.async { self.powerState() }
      }
    }
    queue.async { self.powerState() }
    #if os(macOS)
    screenCount = NSScreen.screens.count
    _ = notifications.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
      object: nil, queue: .main) { [self] _ in
        let count = NSScreen.screens.count
        let state = count > screenCount ? "plug" : (count < screenCount ? "unplug" : "mode")
        screenCount = count
        let mode = CGDisplayCopyDisplayMode(CGMainDisplayID())
        let w = mode?.pixelWidth ?? 0, h = mode?.pixelHeight ?? 0
        let hz = Int((mode?.refreshRate ?? 0) * 1000)
        queue.async {
          self.record("display_change", 0, ["screens":count, "w":w,"h":h,"refreshMilliHz":hz,"state":state])
        }
    }
    #endif
    timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(10))
    timer.setEventHandler { [self] in queue.async { self.tick() } }
    timer.resume()
  }

  private func tick() {
    let t = now
    if paused || t - last > 1500 { sent = nil }
    last = t
    if paused { return }
    if let s = sent {
      if t - s >= 1000 && !warned {
        warned = true
        record("main_thread_stall", t - s)
        let deadline = DispatchTime(uptimeNanoseconds: origin + (s + 3000) * 1_000_000)
        queue.asyncAfter(deadline: deadline) { [self] in
          if sent == s && !sampled && !paused && now - last < 1500 {
            sampled = true
            sample()
          }
        }
      }
      if t - s >= 3000 && !sampled { sampled = true; sample() }
      return
    }
    sent = t
    warned = false
    sampled = false
    DispatchQueue.main.async { [self] in
      queue.async {
        guard self.sent == t else { return }
        let delay = self.now - t
        if delay >= 1000 && !self.warned { self.record("main_thread_stall", delay) }
        if delay >= 1000 { self.record("main_thread_recovered", delay) }
        self.sent = nil
      }
    }
  }

  static func openLog(_ name: String, limit: Int = 2 << 20) -> FileHandle? {
    let url = directory.appendingPathComponent(name)
    var st = stat()
    if lstat(url.path, &st) == 0 && st.st_size >= limit {
      let prev = url.deletingPathExtension().appendingPathExtension("1." + url.pathExtension)
      _ = rename(url.path, prev.path)
    }
    let fd = open(url.path, O_CREAT | O_APPEND | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
    return fd < 0 ? nil : FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }

  static var day: String {
    String(ISO8601DateFormatter().string(from: Date()).prefix(10)).replacingOccurrences(of: "-", with: "")
  }

  #if os(macOS)
  static func stderr(_ role: String) -> FileHandle {
    openLog("helper-\(role)-\(day).stderr.log") ?? FileHandle.standardError
  }

  static func exit(_ child: Process) {
    let line = "\n[exit pid=\(child.processIdentifier) status=\(child.terminationStatus) reason=\(child.terminationReason.rawValue)]\n"
    try? (child.standardError as? FileHandle)?.write(contentsOf: Data(line.utf8))
  }
  #endif

  private func powerState() {
    let info = ProcessInfo.processInfo
    record("power_change", 0, ["state":info.isLowPowerModeEnabled ? "low" : "normal",
                              "level":info.thermalState.rawValue])
  }

  func capture(_ state: String, code: Int = 0) {
    queue.async {
      self.record("capture_change", 0, ["state":state,"source":"sck","code":code])
    }
  }

  func virtualCount(_ count: Int, created: Bool) {
    queue.async {
      self.record("display_change", 0, ["state": created ? "created" : "removed","virtual":count])
    }
  }

  private func record(_ event: String, _ delay: UInt64, _ fields: [String:Any]? = nil) {
    #if os(macOS)
    let proc = "native-mac", limit = 4 << 20
    #else
    let proc = "native-ios", limit = 2 << 20
    #endif
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let row: [String:Any] = ["ts":fmt.string(from: Date()),"monoMs":now,"pid":getpid(),"sid":"-",
      "proc":proc,"mod":"watchdog","lvl":event.hasSuffix("stall") ? "WARN" : "INFO",
      "ev":event,"kv":fields ?? ["blockedMs":delay]]
    guard var data = try? JSONSerialization.data(withJSONObject: row) else { return }
    data.append(10)
    try? Self.openLog("native-\(getpid())-\(Self.day).jsonl", limit: limit - 512)?.write(contentsOf:data)
  }

  private func sample() {
    // Allocate before suspending. Never dereference a foreign frame pointer
    // directly, or call the allocator / dynamic loader until after resume.
    var pcs = [UInt64](repeating: 0, count: 48)
    let n = pcs.withUnsafeMutableBufferPointer { capture($0) }
    let name = "hang-\(getpid())-\(Int(Date().timeIntervalSince1970)).log"
    guard let file = Self.openLog(name) else { return }
    for pc in pcs.prefix(n) {
      guard let address = UnsafeRawPointer(bitPattern: UInt(pc)) else { continue }
      var info = Dl_info()
      guard dladdr(address, &info) != 0, let base = info.dli_fbase else { continue }
      let symbol = info.dli_sname.map { String(cString:$0) } ?? "?"
      let image = info.dli_fname.map { URL(fileURLWithPath:String(cString:$0)).lastPathComponent } ?? "?"
      let offset = String(pc - UInt64(UInt(bitPattern:base)), radix:16)
      try? file.write(contentsOf:Data("native+0x\(offset)\n\(image) \(symbol)\n".utf8))
    }
  }

  private func capture(_ pcs: UnsafeMutableBufferPointer<UInt64>) -> Int {
    #if arch(arm64)
    var state = arm_thread_state64_t()
    let flavor = ARM_THREAD_STATE64
    #else
    var state = x86_thread_state64_t()
    let flavor = x86_THREAD_STATE64
    #endif
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:state) / 4)
    var pair: (UInt64,UInt64) = (0,0)
    let task = mach_task_self_
    guard thread_suspend(thread) == KERN_SUCCESS else { return 0 }
    defer { thread_resume(thread) }
    let status = withUnsafeMutablePointer(to:&state) { ptr in
      ptr.withMemoryRebound(to:natural_t.self,capacity:Int(count)) {
        thread_get_state(thread,thread_state_flavor_t(flavor),$0,&count)
      }
    }
    guard status == KERN_SUCCESS else { return 0 }
    #if arch(arm64)
    pcs[0] = state.__pc & 0x0000ffffffffffff
    var fp = state.__fp
    #else
    pcs[0] = state.__rip
    var fp = state.__rbp
    #endif
    var n = 1
    while n < pcs.count && fp != 0 && fp % 8 == 0 {
      #if os(iOS)
      // The public iOS SDK exposes vm_read_overwrite for this 64-bit task.
      var size: vm_size_t = 0
      let result = withUnsafeMutablePointer(to: &pair) {
        vm_read_overwrite(task, vm_address_t(fp), 16, vm_address_t(UInt(bitPattern: $0)), &size)
      }
      #else
      var size: mach_vm_size_t = 0
      let result = withUnsafeMutablePointer(to:&pair) {
        mach_vm_read_overwrite(task,fp,16,mach_vm_address_t(UInt(bitPattern:$0)),&size)
      }
      #endif
      guard result == KERN_SUCCESS && size == 16 else { break }
      pcs[n] = pair.1 & 0x0000ffffffffffff
      n += 1
      if pair.0 <= fp || pair.0 - fp > 1048576 { break }
      fp = pair.0
    }
    return n
  }
}
