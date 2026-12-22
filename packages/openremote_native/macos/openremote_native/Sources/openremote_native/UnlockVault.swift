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
import LocalAuthentication
import Security

/// The local signing identity uses the macOS login keychain. A fresh Touch
/// ID evaluation gates access to entries in the biometric service.
enum UnlockVault {
  static func handle(_ method: String, _ args: [String: Any], _ reply: @escaping (Any?) -> Void) {
    if method == "unlockVaultBiometrics" {
      reply(LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil))
      return
    }
    guard let slot = args["slot"] as? String, UUID(uuidString: slot) != nil else {
      reply(false)
      return
    }
    let verify = args["verify"] as? Bool == true
    let prompt = args["prompt"] as? String ?? "Unlock remote device"
    let secret = args["secret"] as? String
    let pairing = !verify && args["purpose"] as? String == "lan"
    func finish(_ value: Any?) { DispatchQueue.main.async { reply(value) } }

    DispatchQueue.global(qos: .userInitiated).async {
      if verify && method != "unlockVaultDelete" {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: prompt) { authorized, _ in
          guard authorized, let domain = biometricDomain(context) else {
            finish(method == "unlockVaultRead" ? nil : false)
            return
          }
          finish(perform(method, slot: slot, verify: true, domain: domain, secret: secret))
        }
      } else {
        finish(perform(method, slot: slot, verify: verify, domain: Data(), secret: secret, pairing: pairing))
      }
    }
  }

  private static func biometricDomain(_ context: LAContext) -> Data? {
    if #available(macOS 15.0, *) { return context.domainState.biometry.stateHash }
    return context.evaluatedPolicyDomainState
  }

  private struct Item: Codable {
    let secret: String
    let domain: Data
  }

  private static func perform(_ method: String, slot: String, verify: Bool, domain: Data, secret: String?, pairing: Bool = false) -> Any? {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: pairing ? "OpenRemote.LocalPairing" :
        (verify ? "OpenRemote.SessionUnlock.Verified" : "OpenRemote.SessionUnlock"),
      kSecAttrAccount as String: slot,
      kSecAttrSynchronizable as String: false,
    ]
    switch method {
    case "unlockVaultWrite":
      guard let secret, !secret.isEmpty, secret.utf8.count <= 384,
            let data = try? JSONEncoder().encode(Item(secret: secret, domain: domain)) else { return false }
      query[kSecValueData as String] = data
      return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    case "unlockVaultRead":
      query[kSecReturnData as String] = true
      var value: CFTypeRef?
      guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
            let data = value as? Data,
            let item = try? JSONDecoder().decode(Item.self, from: data),
            item.domain == domain
      else { return nil }
      return item.secret
    case "unlockVaultDelete":
      let status = SecItemDelete(query as CFDictionary)
      return status == errSecSuccess || status == errSecItemNotFound
    default:
      return false
    }
  }
}
