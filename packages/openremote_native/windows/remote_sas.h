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

// Ctrl+Alt+Del for a viewer (input kind "sas"): only a service may raise
// the secure attention sequence, so the OpenRemote service (internal/winsvc)
// calls SendSAS when asked on its pipe. Sessions offer it ("sas" in their
// session-state `supports`) while that service is running.
#ifndef OPENREMOTE_NATIVE_REMOTE_SAS_H_
#define OPENREMOTE_NATIVE_REMOTE_SAS_H_

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#pragma comment(lib, "advapi32.lib")

#include <string>
#include <thread>

namespace openremote_native {
namespace sas {

// The OpenRemote service is running (checked at most every 5 s).
inline bool Available() {
  static ULONGLONG checked = 0;
  static bool running = false;
  const ULONGLONG now = ::GetTickCount64();
  if (checked != 0 && now - checked < 5000) return running;
  checked = now;
  running = false;
  if (SC_HANDLE scm = ::OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT)) {
    if (SC_HANDLE service = ::OpenServiceW(scm, L"OpenRemote", SERVICE_QUERY_STATUS)) {
      SERVICE_STATUS status{};
      running = ::QueryServiceStatus(service, &status) && status.dwCurrentState == SERVICE_RUNNING;
      ::CloseServiceHandle(service);
    }
    ::CloseServiceHandle(scm);
  }
  return running;
}

// Asks the service, off the calling thread (input is replayed in order and
// must not wait on the pipe).
inline void Send() {
  std::thread([] {
    HANDLE service = ::CreateFileW(L"\\\\.\\pipe\\openremote-service", GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                                   OPEN_EXISTING, 0, nullptr);
    if (service == INVALID_HANDLE_VALUE) return;
    const std::string request = "{\"sas\":true}\n";
    DWORD wrote = 0;
    if (::WriteFile(service, request.data(), static_cast<DWORD>(request.size()), &wrote, nullptr)) {
      char reply[256];
      DWORD got = 0;
      ::ReadFile(service, reply, sizeof(reply), &got, nullptr);
    }
    ::CloseHandle(service);
  }).detach();
}

}  // namespace sas
}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_SAS_H_
