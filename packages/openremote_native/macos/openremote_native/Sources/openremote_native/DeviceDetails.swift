// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import Darwin
import Foundation
import Metal
import SystemConfiguration

enum DeviceDetails {
  static func read() -> [String: Any] {
    let process = ProcessInfo.processInfo
    let version = process.operatingSystemVersion
    var details: [String: Any] = [
      "osVersion": "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
      "memoryBytes": Int64(process.physicalMemory),
    ]
    if let cpu = cpuName() { details["cpu"] = cpu }
    let graphics = Set(MTLCopyAllDevices().map(\.name)).sorted()
    if !graphics.isEmpty { details["gpu"] = graphics.joined(separator: ", ") }

    // Publish adapter names. Hardware addresses are unnecessary for this view.
    let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
    let names = Set(interfaces.compactMap { interface -> String? in
      guard let type = SCNetworkInterfaceGetInterfaceType(interface),
            type == kSCNetworkInterfaceTypeEthernet || type == kSCNetworkInterfaceTypeIEEE80211
      else { return nil }
      return SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
    })
    if !names.isEmpty { details["network"] = names.sorted().joined(separator: ", ") }
    return details
  }

  private static func cpuName() -> String? {
    var size = 0
    guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0,
          size > 1 else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0
    else { return nil }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
  }
}
