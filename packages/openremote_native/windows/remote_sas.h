// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
