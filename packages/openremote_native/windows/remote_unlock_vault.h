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

#ifndef OPENREMOTE_REMOTE_UNLOCK_VAULT_H_
#define OPENREMOTE_REMOTE_UNLOCK_VAULT_H_

#include <wincred.h>

#include <string_view>
#include <utility>

#include "remote_json.h"

namespace openremote_native {

inline flutter::EncodableValue UnlockVault(std::string_view method, const flutter::EncodableMap& args) {
  using flutter::EncodableValue;
  if (method == "unlockVaultBiometrics") return EncodableValue(false);
  const auto slot = json::Str(args, "slot");
  if (slot.size() != 36 || slot.find_first_not_of("0123456789abcdefABCDEF-") != std::string::npos ||
      json::Bool(args, "verify")) {
    return EncodableValue(false);
  }
  const auto name = L"OpenRemote/SessionUnlock/" + std::wstring(slot.begin(), slot.end());
  if (method == "unlockVaultWrite") {
    auto secret = json::Str(args, "secret");
    if (secret.empty() || secret.size() > 384) return EncodableValue(false);
    CREDENTIALW credential{};
    credential.Type = CRED_TYPE_GENERIC;
    credential.TargetName = const_cast<wchar_t*>(name.c_str());
    credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
    credential.CredentialBlob = reinterpret_cast<BYTE*>(secret.data());
    credential.CredentialBlobSize = static_cast<DWORD>(secret.size());
    const bool saved = ::CredWriteW(&credential, 0) != FALSE;
    ::SecureZeroMemory(secret.data(), secret.size());
    return EncodableValue(saved);
  }
  if (method == "unlockVaultRead") {
    PCREDENTIALW credential = nullptr;
    if (!::CredReadW(name.c_str(), CRED_TYPE_GENERIC, 0, &credential)) return EncodableValue();
    std::string secret(reinterpret_cast<const char*>(credential->CredentialBlob), credential->CredentialBlobSize);
    ::SecureZeroMemory(credential->CredentialBlob, credential->CredentialBlobSize);
    ::CredFree(credential);
    return EncodableValue(std::move(secret));
  }
  const bool removed = ::CredDeleteW(name.c_str(), CRED_TYPE_GENERIC, 0) != FALSE;
  return EncodableValue(removed || ::GetLastError() == ERROR_NOT_FOUND);
}

}  // namespace openremote_native
#endif
