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
