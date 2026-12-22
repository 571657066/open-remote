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

#include <algorithm>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kInstanceProperty[] = L"OpenRemote.MainWindow";

// One main window per installed copy; test builds elsewhere stay independent.
std::wstring InstanceName() {
  wchar_t path[MAX_PATH * 4]{};
  ::GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  ::CharLowerW(path);
  unsigned long long hash = 14695981039346656037ull;
  for (const wchar_t *c = path; *c; ++c) hash = (hash ^ *c) * 1099511628211ull;
  return L"Local\\OpenRemote-" + std::to_wstring(hash);
}

HANDLE InstanceTag(const std::wstring &name) {
  return reinterpret_cast<HANDLE>(static_cast<UINT_PTR>(::GlobalFindAtomW(name.c_str())));
}

bool ShowRunningInstance(const std::wstring &name) {
  const HANDLE tag = InstanceTag(name);
  if (!tag) return false;
  struct Search { HANDLE tag; HWND found; } search{tag, nullptr};
  ::EnumWindows([](HWND hwnd, LPARAM data) -> BOOL {
    auto *s = reinterpret_cast<Search *>(data);
    if (::GetPropW(hwnd, kInstanceProperty) != s->tag) return TRUE;
    s->found = hwnd;
    return FALSE;
  }, reinterpret_cast<LPARAM>(&search));
  if (!search.found) return false;
  DWORD pid = 0;
  ::GetWindowThreadProcessId(search.found, &pid);
  ::AllowSetForegroundWindow(pid);
  return ::PostMessageW(search.found, ::RegisterWindowMessageW(L"OpenRemote.ShowMainWindow"), 0, 0) != FALSE;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  const bool session_window = !command_line_arguments.empty() &&
                              command_line_arguments.front() == "--session-window";
  const std::wstring instance_name = InstanceName();
  // Keep ownership until process exit, including engine teardown.
  HANDLE instance_mutex = nullptr;
  ATOM instance_atom = 0;
  if (!session_window) {
    // A hidden window answers a second launch by coming back. While the
    // previous copy is still closing there is none, so wait for its exit.
    instance_mutex = ::CreateMutexW(nullptr, FALSE, instance_name.c_str());
    for (int i = 0; ; ++i) {
      if (instance_mutex) {
        const DWORD wait = ::WaitForSingleObject(instance_mutex, 0);
        if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) break;
        if (wait != WAIT_TIMEOUT) return EXIT_FAILURE;
      } else if (::GetLastError() != ERROR_ACCESS_DENIED) {
        return EXIT_FAILURE;
      }
      if (ShowRunningInstance(instance_name)) return EXIT_SUCCESS;
      // A slow startup must not turn the timeout into a second main window.
      if (i == 50) return EXIT_FAILURE;
      ::Sleep(200);
      if (!instance_mutex) instance_mutex = ::CreateMutexW(nullptr, FALSE, instance_name.c_str());
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!session_window && !::AttachConsole(ATTACH_PARENT_PROCESS) &&
      ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, !session_window);
  // 960 x 640 logical pixels, shrunk to fit the work area, centred.
  RECT work{};
  ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
  const double scale = ::GetDpiForSystem() / 96.0;
  const int work_w = static_cast<int>((work.right - work.left) / scale);
  const int work_h = static_cast<int>((work.bottom - work.top) / scale);
  const int width = std::min(960, work_w - 40);
  const int height = std::min(640, work_h - 24);
  Win32Window::Point origin(static_cast<int>(work.left / scale) + (work_w - width) / 2,
                            static_cast<int>(work.top / scale) + (work_h - height) / 2);
  Win32Window::Size size(width, height);
  const bool zh_ui = PRIMARYLANGID(::GetUserDefaultUILanguage()) == LANG_CHINESE;
  if (!window.Create(zh_ui ? L"\u5f00\u6e90\u8fdc\u63a7" : L"Open Remote", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  if (!session_window) {
    instance_atom = ::GlobalAddAtomW(instance_name.c_str());
    ::SetPropW(window.GetHandle(), kInstanceProperty, InstanceTag(instance_name));
    // A copy running as administrator still answers a normal launch.
    ::ChangeWindowMessageFilterEx(window.GetHandle(),
        ::RegisterWindowMessageW(L"OpenRemote.ShowMainWindow"), MSGFLT_ALLOW, nullptr);
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_atom) ::GlobalDeleteAtom(instance_atom);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
