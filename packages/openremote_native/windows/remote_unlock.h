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

#ifndef OPENREMOTE_REMOTE_UNLOCK_H_
#define OPENREMOTE_REMOTE_UNLOCK_H_

#include <oleauto.h>
#include <sddl.h>
#include <lm.h>
#include <uiautomationclient.h>
#include <wrl/client.h>
#include <wtsapi32.h>

#include <chrono>
#include <string>
#include <vector>

#include "remote_json.h"
#include "remote_media.h"

namespace openremote_native::remote_unlock {

using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
using namespace std::chrono_literals;

struct Console {
  DWORD session = 0;
  std::string principal;
  std::wstring account;
  std::wstring display_name;
  bool locked = false;
};

inline Console ReadConsole(bool with_display_name = false) {
  Console result;
  DWORD session = 0;
  if (!::ProcessIdToSessionId(::GetCurrentProcessId(), &session) ||
      session == 0 || session != ::WTSGetActiveConsoleSessionId()) return result;
  LPWSTR data = nullptr;
  DWORD size = 0;
  if (!::WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, session, WTSSessionInfoEx, &data, &size)) return result;
  const auto* info = reinterpret_cast<const WTSINFOEXW*>(data);
  if (size >= sizeof(WTSINFOEXW) && info->Level == 1) {
    const auto& entry = info->Data.WTSInfoExLevel1;
    if (entry.SessionState == WTSActive &&
        (entry.SessionFlags == WTS_SESSIONSTATE_LOCK || entry.SessionFlags == WTS_SESSIONSTATE_UNLOCK)) {
      result.locked = entry.SessionFlags == WTS_SESSIONSTATE_LOCK;
      result.session = session;
      result.account = entry.UserName;
    }
  }
  ::WTSFreeMemory(data);
  if (result.account.empty()) return {};
  HANDLE token = nullptr;
  if (!::WTSQueryUserToken(session, &token)) return {};
  DWORD bytes = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &bytes);
  std::vector<unsigned char> buffer(bytes);
  LPWSTR sid = nullptr;
  if (bytes != 0 && ::GetTokenInformation(token, TokenUser, buffer.data(), bytes, &bytes) &&
      ::ConvertSidToStringSidW(reinterpret_cast<const TOKEN_USER*>(buffer.data())->User.Sid, &sid)) {
    const std::wstring value(sid);
    result.principal.assign(value.begin(), value.end());  // SID is ASCII.
    ::LocalFree(sid);
  }
  LPBYTE user = nullptr;
  if (with_display_name && ::NetUserGetInfo(nullptr, result.account.c_str(), 10, &user) == NERR_Success && user) {
    const auto* details = reinterpret_cast<const USER_INFO_10*>(user);
    if (details->usri10_full_name) result.display_name = details->usri10_full_name;
    ::NetApiBufferFree(user);
  }
  ::CloseHandle(token);
  return result;
}

inline bool OnDesktop(const wchar_t* expected) {
  AttachToInputDesktop();
  wchar_t name[128]{};
  return ::GetUserObjectInformationW(::GetThreadDesktop(::GetCurrentThreadId()), UOI_NAME, name,
                                     sizeof(name), nullptr) && ::_wcsicmp(name, expected) == 0 &&
         InputDesktopName() == (::wcscmp(expected, L"Winlogon") == 0 ? "Winlogon" : "Default");
}

enum class SignInSurface { kNone, kCover, kCredentials, kOther };

struct SignInWindow {
  SignInSurface surface;
  DWORD process = 0;
};

inline SignInWindow CurrentSignInWindow() {
  HWND window = ::GetForegroundWindow();
  if (!window) {
    // The foreground can be temporarily null while the lock desktop starts.
    GUITHREADINFO info{};
    info.cbSize = sizeof(info);
    if (::GetGUIThreadInfo(0, &info)) window = info.hwndActive;
  }
  if (!window) return {SignInSurface::kNone};
  DWORD pid = 0;
  ::GetWindowThreadProcessId(window, &pid);
  HANDLE process = pid != 0 ? ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) : nullptr;
  if (!process) return {SignInSurface::kOther};
  wchar_t path[MAX_PATH]{};
  DWORD length = static_cast<DWORD>(std::size(path));
  const bool have_path = ::QueryFullProcessImageNameW(process, 0, path, &length) != FALSE;
  ::CloseHandle(process);
  if (!have_path) return {SignInSurface::kOther};
  wchar_t system[MAX_PATH]{};
  const auto size = ::GetSystemDirectoryW(system, static_cast<UINT>(std::size(system)));
  if (size != 0 && size < std::size(system)) {
    const std::wstring expected = std::wstring(system) + L"\\LogonUI.exe";
    if (::_wcsicmp(path, expected.c_str()) == 0) return {SignInSurface::kCredentials, pid};
  }
  wchar_t windows[MAX_PATH]{};
  const auto root = ::GetWindowsDirectoryW(windows, static_cast<UINT>(std::size(windows)));
  if (root != 0 && root < std::size(windows)) {
    const std::wstring cover = std::wstring(windows) + L"\\SystemApps\\Microsoft.LockApp_cw5n1h2txyewy\\LockApp.exe";
    if (::_wcsicmp(path, cover.c_str()) == 0) return {SignInSurface::kCover, pid};
  }
  return {SignInSurface::kOther};
}

// Used only while the same console user is locked on the Winlogon desktop.
constexpr WORD WakeKey(SignInSurface surface) {
  switch (surface) {
    case SignInSurface::kCover:
    case SignInSurface::kNone:
      return VK_SPACE;
    case SignInSurface::kCredentials:
      return VK_LSHIFT;  // Wake without editing or submitting a credential field.
    case SignInSurface::kOther:
      return 0;
  }
  return 0;
}

inline bool SameName(BSTR value, const wchar_t* expected) {
  return value && ::CompareStringOrdinal(value, static_cast<int>(::SysStringLen(value)), expected, -1, TRUE) ==
                      CSTR_EQUAL;
}

inline bool ContainsAccount(IUIAutomation* automation, IUIAutomationElement* group, const std::wstring& account) {
  if (account.empty()) return false;
  VARIANT name{};
  name.vt = VT_BSTR;
  name.bstrVal = ::SysAllocString(account.c_str());
  if (!name.bstrVal) return false;
  ComPtr<IUIAutomationCondition> by_name, by_text, by_account;
  const HRESULT named = automation->CreatePropertyCondition(UIA_NamePropertyId, name, &by_name);
  ::VariantClear(&name);
  VARIANT text{};
  text.vt = VT_I4;
  text.lVal = UIA_TextControlTypeId;
  if (FAILED(named) || FAILED(automation->CreatePropertyCondition(UIA_ControlTypePropertyId, text, &by_text)) ||
      FAILED(automation->CreateAndCondition(by_name.Get(), by_text.Get(), &by_account))) return false;
  ComPtr<IUIAutomationElement> match;
  return SUCCEEDED(group->FindFirst(TreeScope_Descendants, by_account.Get(), &match)) && match;
}

inline bool CredentialFocused(const Console& console, bool pin, SignInWindow foreground) {
  if (foreground.surface != SignInSurface::kCredentials) return false;
  const DWORD pid = foreground.process;
  ComPtr<IUIAutomation> automation;
  if (FAILED(::CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(automation.GetAddressOf())))) return false;
  ComPtr<IUIAutomationElement> field;
  int owner = 0;
  CONTROLTYPEID control = 0;
  BOOL password = FALSE;
  if (FAILED(automation->GetFocusedElement(&field)) || !field ||
      FAILED(field->get_CurrentProcessId(&owner)) || static_cast<DWORD>(owner) != pid ||
      FAILED(field->get_CurrentControlType(&control)) || control != UIA_EditControlTypeId ||
      FAILED(field->get_CurrentIsPassword(&password)) || !password) return false;
  BSTR name = nullptr;
  if (FAILED(field->get_CurrentName(&name))) return false;
  const bool matched = pin ?
    (SameName(name, L"PIN") || SameName(name, L"Windows Hello PIN") || SameName(name, L"PIN (Windows Hello)") ||
     SameName(name, L"输入 PIN") || SameName(name, L"輸入 PIN")) :
    (SameName(name, L"Password") || SameName(name, L"密码") || SameName(name, L"密碼"));
  ::SysFreeString(name);
  if (!matched) return false;

  // Match the active session's account inside the credential pane. The
  // account switcher, a challenge phrase and UAC must never accept a secret.
  ComPtr<IUIAutomationTreeWalker> walker;
  if (FAILED(automation->get_ControlViewWalker(&walker))) return false;
  for (int depth = 0; depth < 3; ++depth) {
    ComPtr<IUIAutomationElement> parent;
    CONTROLTYPEID type = 0;
    if (FAILED(walker->GetParentElement(field.Get(), &parent)) || !parent ||
        FAILED(parent->get_CurrentControlType(&type)) ||
        type == UIA_WindowControlTypeId || type == UIA_ListControlTypeId ||
        type == UIA_ListItemControlTypeId) return false;
    if (ContainsAccount(automation.Get(), parent.Get(), console.account) ||
        ContainsAccount(automation.Get(), parent.Get(), console.display_name)) return true;
    field = std::move(parent);
  }
  return false;
}

inline void Tap(WORD key) {
  INPUT event{};
  event.type = INPUT_KEYBOARD;
  event.ki.wVk = key;
  event.ki.wScan = static_cast<WORD>(::MapVirtualKeyW(key, MAPVK_VK_TO_VSC));
  if (::SendInput(1, &event, sizeof(INPUT)) != 1) return;
  // Match a real key tap so the cover has time to recognize the key-down.
  ::Sleep(40);
  event.ki.dwFlags = KEYEVENTF_KEYUP;
  ::SendInput(1, &event, sizeof(INPUT));
}

inline bool Submit(std::string secret, bool enter) {
  const auto length = static_cast<int>(secret.size());
  const int count = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, secret.data(), length, nullptr, 0);
  if (count <= 0) {
    ::SecureZeroMemory(secret.data(), secret.size());
    return false;
  }
  std::wstring characters(static_cast<size_t>(count), L'\0');
  ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, secret.data(), length, characters.data(), count);
  ::SecureZeroMemory(secret.data(), secret.size());
  std::vector<INPUT> events;
  events.reserve((characters.size() + 4) * 2);
  const auto key = [&](WORD code, DWORD flags = 0) {
    INPUT event{};
    event.type = INPUT_KEYBOARD;
    event.ki.wVk = code;
    event.ki.dwFlags = flags;
    events.push_back(event);
  };
  key(VK_CONTROL);
  key('A');
  key('A', KEYEVENTF_KEYUP);
  key(VK_CONTROL, KEYEVENTF_KEYUP);
  key(VK_BACK);
  key(VK_BACK, KEYEVENTF_KEYUP);
  for (wchar_t unit : characters) {
    INPUT event{};
    event.type = INPUT_KEYBOARD;
    event.ki.wScan = unit;
    event.ki.dwFlags = KEYEVENTF_UNICODE;
    events.push_back(event);
    event.ki.dwFlags |= KEYEVENTF_KEYUP;
    events.push_back(event);
  }
  ::SecureZeroMemory(characters.data(), characters.size() * sizeof(wchar_t));
  if (enter) {
    key(VK_RETURN);
    key(VK_RETURN, KEYEVENTF_KEYUP);
  }
  const auto total = static_cast<UINT>(events.size());
  const bool sent = ::SendInput(total, events.data(), sizeof(INPUT)) == total;
  ::SecureZeroMemory(events.data(), events.size() * sizeof(INPUT));
  return sent;
}

template <typename Stopping>
EncodableMap Run(EncodableMap& request, Stopping stopping) {
  const auto action = json::Str(request, "action");
  const auto current = ReadConsole(true);
  auto report = [&](const char* status) {
    return EncodableMap{{EncodableValue("id"), EncodableValue(json::Str(request, "id"))},
                        {EncodableValue("status"), EncodableValue(status)}};
  };
  if (current.principal.empty()) return report("unsupported");
  if (action == "state") {
    auto state = report(current.locked ? "locked" : "unlocked");
    state[EncodableValue("platform")] = EncodableValue("windows");
    state[EncodableValue("principal")] = EncodableValue(current.principal);
    return state;
  }
  const bool test = action == "test";
  const auto method = json::Str(request, "method");
  const bool pin = method == "pin";
  auto* secret = std::get_if<std::string>(&request[EncodableValue("secret")]);
  if ((!test && action != "unlock") || (!pin && method != "password") ||
      !secret || secret->empty() || secret->size() > 384 ||
      secret->find_first_of("\r\n\t") != std::string::npos) return report("unsupported");
  if (current.principal != json::Str(request, "principal")) return report("changed");
  if (test && current.locked) return report("already-locked");
  if (!test && !current.locked) return report("already-unlocked");
  if (test && (!OnDesktop(L"Default") || stopping() || !::LockWorkStation())) return report("manual");

  const auto ready_until = std::chrono::steady_clock::now() + 8s;
  std::chrono::steady_clock::time_point next_wake;
  int wake_attempts = 0;
  while (!stopping() && std::chrono::steady_clock::now() < ready_until) {
    const auto actual = ReadConsole();
    if (actual.session != current.session || actual.principal != current.principal) return report("changed");
    if (actual.locked && OnDesktop(L"Winlogon")) {
      const auto foreground = CurrentSignInWindow();
      if (CredentialFocused(current, pin, foreground)) {
        const auto last = ReadConsole();
        if (last.session != current.session || last.principal != current.principal ||
            !last.locked || !OnDesktop(L"Winlogon") || stopping()) return report("changed");
        if (!CredentialFocused(current, pin, CurrentSignInWindow())) continue;
        if (!Submit(std::move(*secret), !pin)) return report("manual");
        if (pin) {
          // Hello can submit a complete PIN itself. Use Enter only if the
          // same account still has its PIN field focused.
          ::Sleep(600);
          const auto after_input = ReadConsole();
          if (stopping() || after_input.session != current.session ||
              after_input.principal != current.principal) return report("changed");
          if (after_input.locked && OnDesktop(L"Winlogon") &&
              CredentialFocused(current, true, CurrentSignInWindow()) && !stopping()) {
            Tap(VK_RETURN);
          }
        }
        const auto unlocked_until = std::chrono::steady_clock::now() + 10s;
        while (!stopping() && std::chrono::steady_clock::now() < unlocked_until) {
          const auto result = ReadConsole();
          if (result.session != current.session || result.principal != current.principal) return report("changed");
          if (!result.locked && InputDesktopName() == "Default") return report("success");
          ::Sleep(150);
        }
        return report("timeout");
      }
      const auto now = std::chrono::steady_clock::now();
      if (next_wake == std::chrono::steady_clock::time_point{}) next_wake = now + 450ms;
      if (now >= next_wake && wake_attempts < 4 && !stopping()) {
        const auto latest = ReadConsole();
        if (latest.session != current.session || latest.principal != current.principal) return report("changed");
        // A single early press can land before Windows finishes showing the clock cover.
        // Recheck the actual input desktop every time; never wake an unrelated UI.
        if (latest.locked && OnDesktop(L"Winlogon")) {
          const WORD key = WakeKey(CurrentSignInWindow().surface);
          if (key != 0) {
            Tap(key);
            ++wake_attempts;
            next_wake = now + 650ms;
          }
        }
      }
    }
    ::Sleep(150);
  }
  return report("manual");
}

}  // namespace openremote_native::remote_unlock
#endif
