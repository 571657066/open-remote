// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

#include "service_autorun.h"

#include <shellapi.h>
#include <winsvc.h>

#include <atomic>
#include <chrono>
#include <cwchar>
#include <condition_variable>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "remote_channel_internal.h"

namespace openremote_native {

namespace {

constexpr wchar_t kServiceName[] = L"OpenRemote";
constexpr wchar_t kServiceDisplayName[] = L"OpenRemoteService v3";
constexpr wchar_t kRegKey[] = L"Software\\OpenRemote";
constexpr wchar_t kRegSkipValue[] = L"AutoServiceSkipFingerprint";

struct ServiceState {
  bool installed = false;
  bool running = false;
  bool needs_update = false;
  bool path_changed = false;
  std::wstring fingerprint;
};

bool QueryFileStamp(const std::wstring& path, std::wstring* stamp) {
  WIN32_FILE_ATTRIBUTE_DATA data{};
  if (!::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &data)) return false;
  if (stamp) {
    *stamp = std::to_wstring(data.nFileSizeHigh) + L":" + std::to_wstring(data.nFileSizeLow) + L":" +
             std::to_wstring(data.ftLastWriteTime.dwHighDateTime) + L":" +
             std::to_wstring(data.ftLastWriteTime.dwLowDateTime);
  }
  return true;
}

std::wstring ParentDir(const std::wstring& path) {
  const auto pos = path.find_last_of(L"\\/");
  return pos == std::wstring::npos ? L"." : path.substr(0, pos);
}

ServiceState QueryServiceState() {
  ServiceState st;
  const std::wstring helper = channel_internal::HelperPath();
  if (!helper.empty()) {
    std::wstring fp = helper;
    std::wstring s1, s2, s3;
    if (QueryFileStamp(helper, &s1)) fp += L"|" + s1;
    const std::wstring dir = ParentDir(helper);
    if (QueryFileStamp(dir + L"\\OpenRemote.exe", &s2)) fp += L"|" + s2;
    if (QueryFileStamp(dir + L"\\openremote_native_plugin.dll", &s3)) fp += L"|" + s3;
    st.fingerprint = fp;
  }

  SC_HANDLE manager = ::OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return st;
  SC_HANDLE service = ::OpenServiceW(manager, kServiceName, SERVICE_QUERY_STATUS | SERVICE_QUERY_CONFIG);
  if (!service) {
    ::CloseServiceHandle(manager);
    return st;
  }
  st.installed = true;
  SERVICE_STATUS status{};
  st.running = ::QueryServiceStatus(service, &status) && status.dwCurrentState == SERVICE_RUNNING;

  DWORD bytes = 0;
  ::QueryServiceConfigW(service, nullptr, 0, &bytes);
  std::vector<BYTE> storage(bytes ? bytes : sizeof(QUERY_SERVICE_CONFIGW));
  auto* config = reinterpret_cast<QUERY_SERVICE_CONFIGW*>(storage.data());
  if (::QueryServiceConfigW(service, config, static_cast<DWORD>(storage.size()), &bytes)) {
    int count = 0;
    LPWSTR* args = ::CommandLineToArgvW(config->lpBinaryPathName, &count);
    const bool display_ok = config->lpDisplayName &&
        ::CompareStringOrdinal(config->lpDisplayName, -1, kServiceDisplayName, -1, FALSE) == CSTR_EQUAL;
    const bool valid = args && (count == 3 || count == 4) &&
        wcscmp(args[1], L"service") == 0 && wcscmp(args[2], L"run") == 0;
    const bool matches = valid && !helper.empty() &&
        ::CompareStringOrdinal(args[count == 4 ? 3 : 0], -1, helper.c_str(), -1, TRUE) == CSTR_EQUAL;
    st.path_changed = valid && !helper.empty() && !matches;
    st.needs_update = !display_ok || !matches;
    if (!st.needs_update && count == 4) {
      WIN32_FILE_ATTRIBUTE_DATA installed{}, local{};
      st.needs_update = !::GetFileAttributesExW(args[0], GetFileExInfoStandard, &installed) ||
          !::GetFileAttributesExW(helper.c_str(), GetFileExInfoStandard, &local) ||
          installed.nFileSizeLow != local.nFileSizeLow ||
          installed.nFileSizeHigh != local.nFileSizeHigh ||
          ::CompareFileTime(&installed.ftLastWriteTime, &local.ftLastWriteTime) < 0;
      // Also refresh when the desktop app or native plugin is newer than the
      // last service registration, so its caller hash manifest is refreshed.
      if (!st.needs_update) {
        const std::wstring app_exe = ParentDir(helper) + L"\\OpenRemote.exe";
        WIN32_FILE_ATTRIBUTE_DATA app_attr{};
        if (::GetFileAttributesExW(app_exe.c_str(), GetFileExInfoStandard, &app_attr) &&
            ::CompareFileTime(&installed.ftLastWriteTime, &app_attr.ftLastWriteTime) < 0) {
          st.needs_update = true;
        }
      }
    }
    if (args) ::LocalFree(args);
  }
  ::CloseServiceHandle(service);
  ::CloseServiceHandle(manager);
  return st;
}

bool StartServiceDirect() {
  SC_HANDLE manager = ::OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return false;
  SC_HANDLE service = ::OpenServiceW(manager, kServiceName, SERVICE_START | SERVICE_QUERY_STATUS);
  if (!service) {
    ::CloseServiceHandle(manager);
    return false;
  }
  bool ok = false;
  SERVICE_STATUS status{};
  if (::QueryServiceStatus(service, &status)) {
    if (status.dwCurrentState == SERVICE_RUNNING) {
      ok = true;
    } else {
      if (::StartServiceW(service, 0, nullptr) ||
          ::GetLastError() == ERROR_SERVICE_ALREADY_RUNNING) {
        for (int i = 0; i < 100; ++i) {
          ::Sleep(200);
          if (!::QueryServiceStatus(service, &status)) break;
          if (status.dwCurrentState == SERVICE_RUNNING) {
            ok = true;
            break;
          }
          if (status.dwCurrentState == SERVICE_STOPPED && i > 5) break;
        }
      }
    }
  }
  ::CloseServiceHandle(service);
  ::CloseServiceHandle(manager);
  return ok;
}

bool ReadSkipFingerprint(const std::wstring& current) {
  if (current.empty()) return false;
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRegKey, 0, KEY_READ, &key) != ERROR_SUCCESS) return false;
  wchar_t buf[1024]{};
  DWORD size = sizeof(buf);
  DWORD type = 0;
  const LONG r = ::RegQueryValueExW(key, kRegSkipValue, nullptr, &type, reinterpret_cast<LPBYTE>(buf), &size);
  ::RegCloseKey(key);
  if (r != ERROR_SUCCESS || type != REG_SZ || size < 2) return false;
  buf[1023] = L'\0';
  return current == buf;
}

void WriteSkipFingerprint(const std::wstring& value) {
  if (value.empty()) return;
  HKEY key = nullptr;
  DWORD disp = 0;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kRegKey, 0, nullptr, 0, KEY_WRITE, nullptr, &key, &disp) != ERROR_SUCCESS) return;
  ::RegSetValueExW(key, kRegSkipValue, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()),
                   static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
  ::RegCloseKey(key);
}

struct InstallBridge {
  std::mutex mutex;
  std::condition_variable cv;
  bool ready = false;
  DWORD launch_error = 0;
  HANDLE process = nullptr;
};

// Runs `open-remote.exe service install` elevated on the UI thread and waits
// for completion on the calling worker thread. Returns exit code or -1 on cancel.
int RunElevatedInstall(HWND hwnd) {
  const std::wstring helper = channel_internal::HelperPath();
  if (helper.empty()) return 13;

  auto bridge = std::make_shared<InstallBridge>();
  channel_internal::OnMain([bridge, hwnd, helper] {
    SHELLEXECUTEINFOW info{sizeof(info)};
    info.fMask = SEE_MASK_NOCLOSEPROCESS;
    info.hwnd = hwnd;
    info.lpVerb = L"runas";
    info.lpFile = helper.c_str();
    info.lpParameters = L"service install";
    info.nShow = SW_HIDE;
    const BOOL ok = ::ShellExecuteExW(&info);
    const DWORD err = ok ? 0 : ::GetLastError();
    std::lock_guard<std::mutex> lock(bridge->mutex);
    bridge->process = info.hProcess;
    bridge->launch_error = err;
    bridge->ready = true;
    bridge->cv.notify_all();
  });

  HANDLE process = nullptr;
  {
    std::unique_lock<std::mutex> lock(bridge->mutex);
    if (!bridge->cv.wait_for(lock, std::chrono::seconds(15), [&] { return bridge->ready; })) {
      return 1;
    }
    process = bridge->process;
  }
  if (!process) {
    return bridge->launch_error == ERROR_CANCELLED ? -1 : 1;
  }
  const DWORD wait = ::WaitForSingleObject(process, 300000);
  DWORD code = 1;
  if (wait == WAIT_OBJECT_0) ::GetExitCodeProcess(process, &code);
  ::CloseHandle(process);
  if (wait != WAIT_OBJECT_0) return 1;
  return code == 11 ? -1 : static_cast<int>(code);
}

}  // namespace

bool IsPrimaryAppProcess() {
  int count = 0;
  LPWSTR* argv = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (!argv) return true;
  bool primary = true;
  for (int i = 1; i < count; ++i) {
    if (wcscmp(argv[i], L"--session-window") == 0 || wcscmp(argv[i], L"multi_window") == 0) {
      primary = false;
      break;
    }
  }
  ::LocalFree(argv);
  return primary;
}

void EnsureHostServiceForAppAsync(HWND hwnd) {
  static std::atomic<bool> started{false};
  bool expected = false;
  if (!started.compare_exchange_strong(expected, true)) return;

  std::thread([hwnd] {
    // Give the Flutter window and tray a moment to come up first.
    ::Sleep(2000);
    for (int attempt = 0; attempt < 2; ++attempt) {
      const ServiceState st = QueryServiceState();
      if (st.installed && !st.needs_update && !st.path_changed) {
        if (st.running) return;
        if (StartServiceDirect()) return;
      }
      if (st.fingerprint.empty()) return;
      // User already declined the UAC install prompt for this exact app build.
      if (ReadSkipFingerprint(st.fingerprint)) return;
      const int code = RunElevatedInstall(hwnd);
      if (code == 0) {
        // InstallImage already starts the service; make sure it is up.
        if (StartServiceDirect() || QueryServiceState().running) return;
      } else if (code == -1 || code == 11) {
        WriteSkipFingerprint(st.fingerprint);
        return;
      } else {
        return;
      }
    }
  }).detach();
}

void StopHostServiceForExit() {
  static std::atomic<bool> done{false};
  bool expected = false;
  if (!done.compare_exchange_strong(expected, true)) return;

  SC_HANDLE manager = ::OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return;
  SC_HANDLE service = ::OpenServiceW(manager, kServiceName, SERVICE_STOP | SERVICE_QUERY_STATUS);
  if (!service) {
    ::CloseServiceHandle(manager);
    return;
  }
  SERVICE_STATUS status{};
  if (::QueryServiceStatus(service, &status) && status.dwCurrentState != SERVICE_STOPPED) {
    ::ControlService(service, SERVICE_CONTROL_STOP, &status);
    for (int i = 0; i < 40; ++i) {
      if (!::QueryServiceStatus(service, &status)) break;
      if (status.dwCurrentState == SERVICE_STOPPED) break;
      ::Sleep(200);
    }
  }
  ::CloseServiceHandle(service);
  ::CloseServiceHandle(manager);
}

}  // namespace openremote_native
