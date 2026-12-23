// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
