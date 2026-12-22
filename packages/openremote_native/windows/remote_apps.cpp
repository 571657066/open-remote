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

#include "remote_apps.h"

#include <windows.h>
#include <bcrypt.h>
#include <propkey.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <wtsapi32.h>

#include <algorithm>
#include <array>
#include <cwctype>
#include <filesystem>
#include <set>
#include <vector>

#include "remote_channel_internal.h"

namespace openremote_native::remote_apps {
namespace {
using Microsoft::WRL::ComPtr;
using channel_internal::Utf8;
using channel_internal::V;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
namespace fs = std::filesystem;

class Apartment {
 public:
  Apartment() : initialized_(SUCCEEDED(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {}
  ~Apartment() { if (initialized_) ::CoUninitialize(); }
  explicit operator bool() const { return initialized_; }

 private:
  bool initialized_;
};

struct App {
  std::string id;
  std::wstring name;
  std::wstring location;
  bool packaged;
  ComPtr<IShellItem> item;
};

std::wstring Lower(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(), [](wchar_t c) { return std::towlower(c); });
  return value;
}

std::string AppId(const std::wstring& key) {
  const std::string data = Utf8(key);
  std::array<UCHAR, 32> hash{};
  if (::BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0,
                   reinterpret_cast<PUCHAR>(const_cast<char*>(data.data())),
                   static_cast<ULONG>(data.size()), hash.data(), static_cast<ULONG>(hash.size())) < 0) return {};
  std::string id = "win:";
  constexpr char hex[] = "0123456789abcdef";
  for (size_t i = 0; i < 12; ++i) {
    id += hex[hash[i] >> 4];
    id += hex[hash[i] & 0xf];
  }
  return id;
}

std::wstring DisplayName(IShellItem* item) {
  PWSTR value = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &value))) return {};
  std::wstring name(value);
  ::CoTaskMemFree(value);
  return name;
}

bool IsAppName(const std::wstring& name) {
  const auto lower = Lower(name);
  return !lower.empty() && lower.rfind(L"uninstall ", 0) != 0 && lower.rfind(L"卸载", 0) != 0;
}

void AddPackagedApps(std::vector<App>& apps, std::set<std::wstring>& seen) {
  ComPtr<IShellItem> folder;
  ComPtr<IEnumShellItems> enumerator;
  if (FAILED(::SHGetKnownFolderItem(FOLDERID_AppsFolder, KF_FLAG_DEFAULT, nullptr,
                                    IID_PPV_ARGS(&folder))) ||
      FAILED(folder->BindToHandler(nullptr, BHID_EnumItems, IID_PPV_ARGS(&enumerator)))) return;
  ComPtr<IShellItem> item;
  while (enumerator->Next(1, item.ReleaseAndGetAddressOf(), nullptr) == S_OK) {
    ComPtr<IShellItem2> item2;
    if (FAILED(item.As(&item2))) continue;
    PWSTR value = nullptr;
    if (FAILED(item2->GetString(PKEY_AppUserModel_ID, &value))) continue;
    const std::wstring aumid(value);
    ::CoTaskMemFree(value);
    // Packaged app IDs use package-family!application. Desktop-generated
    // AppUserModelIDs are resolved through their installed Start Menu links.
    if (aumid.find(L'!') == std::wstring::npos) continue;
    auto name = DisplayName(item.Get());
    const auto key = L"aumid|" + Lower(aumid);
    if (!IsAppName(name) || !seen.insert(key).second) continue;
    apps.push_back({AppId(key), std::move(name), aumid, true, item});
  }
}

void AddLinks(REFKNOWNFOLDERID known_folder, std::vector<App>& apps, std::set<std::wstring>& seen) {
  PWSTR value = nullptr;
  if (FAILED(::SHGetKnownFolderPath(known_folder, KF_FLAG_DEFAULT, nullptr, &value))) return;
  const fs::path root(value);
  ::CoTaskMemFree(value);
  std::error_code error;
  fs::recursive_directory_iterator entries(root, fs::directory_options::skip_permission_denied, error);
  for (; !error && entries != fs::recursive_directory_iterator(); entries.increment(error)) {
    const auto& path = entries->path();
    if (Lower(path.extension().wstring()) != L".lnk") continue;
    std::error_code entry_error;
    if (!entries->is_regular_file(entry_error) || entries->is_symlink(entry_error)) continue;
    ComPtr<IShellLinkW> link;
    ComPtr<IPersistFile> persisted;
    if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link))) ||
        FAILED(link.As(&persisted)) || FAILED(persisted->Load(path.c_str(), STGM_READ))) continue;
    std::array<wchar_t, 32768> target{};
    if (FAILED(link->GetPath(target.data(), static_cast<int>(target.size()), nullptr, 0)) || !target[0]) continue;
    auto name = path.stem().wstring();
    const fs::path executable(target.data());
    const auto filename = Lower(executable.filename().wstring());
    if (!IsAppName(name) || executable.empty() || Lower(executable.extension().wstring()) != L".exe") continue;
    if (filename == L"msiexec.exe") {
      std::array<wchar_t, 32768> args{};
      link->GetArguments(args.data(), static_cast<int>(args.size()));
      const auto arguments = Lower(args.data());
      if (arguments.find(L"/x") != std::wstring::npos || arguments.find(L"-x") != std::wstring::npos) continue;
    }
    const auto key = L"exe|" + Lower(executable.lexically_normal().wstring());
    if (!seen.insert(key).second) continue;
    ComPtr<IShellItem> item;
    if (SUCCEEDED(::SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&item)))) {
      const auto display = DisplayName(item.Get());
      if (!display.empty()) name = display;
    }
    if (IsAppName(name)) apps.push_back({AppId(key), std::move(name), path.wstring(), false, item});
  }
}

std::vector<App> Scan() {
  std::vector<App> apps;
  std::set<std::wstring> seen;
  AddPackagedApps(apps, seen);
  AddLinks(FOLDERID_Programs, apps, seen);
  AddLinks(FOLDERID_CommonPrograms, apps, seen);
  apps.erase(std::remove_if(apps.begin(), apps.end(), [](const App& a) { return a.id.empty(); }), apps.end());
  std::sort(apps.begin(), apps.end(), [](const App& a, const App& b) {
    const int order = ::CompareStringOrdinal(a.name.c_str(), -1, b.name.c_str(), -1, TRUE);
    return order == CSTR_EQUAL ? a.id < b.id : order == CSTR_LESS_THAN;
  });
  return apps;
}

std::vector<uint8_t> IconPng(IShellItem* item, IWICImagingFactory* wic) {
  if (!item || !wic) return {};
  ComPtr<IShellItemImageFactory> images;
  HBITMAP bitmap = nullptr;
  if (FAILED(item->QueryInterface(IID_PPV_ARGS(&images))) ||
      FAILED(images->GetImage({64, 64}, SIIGBF_ICONONLY | SIIGBF_BIGGERSIZEOK, &bitmap))) return {};
  ComPtr<IWICBitmap> source;
  const HRESULT converted = wic->CreateBitmapFromHBITMAP(bitmap, nullptr, WICBitmapUsePremultipliedAlpha, &source);
  ::DeleteObject(bitmap);
  if (FAILED(converted)) return {};
  ComPtr<IWICBitmapScaler> scaled;
  ComPtr<IWICFormatConverter> rgba;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  if (FAILED(wic->CreateBitmapScaler(&scaled)) ||
      FAILED(scaled->Initialize(source.Get(), 64, 64, WICBitmapInterpolationModeFant)) ||
      FAILED(wic->CreateFormatConverter(&rgba)) ||
      FAILED(rgba->Initialize(scaled.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone,
                              nullptr, 0, WICBitmapPaletteTypeCustom)) ||
      FAILED(::CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) || FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->WriteSource(rgba.Get(), nullptr)) || FAILED(frame->Commit()) ||
      FAILED(encoder->Commit())) return {};
  STATSTG size{};
  if (FAILED(stream->Stat(&size, STATFLAG_NONAME)) || size.cbSize.QuadPart > 24 * 1024 ||
      FAILED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) return {};
  std::vector<uint8_t> bytes(static_cast<size_t>(size.cbSize.QuadPart));
  ULONG read = 0;
  if (FAILED(stream->Read(bytes.data(), static_cast<ULONG>(bytes.size()), &read)) || read != bytes.size()) return {};
  return bytes;
}

bool Locked(DWORD session) {
  PWSTR buffer = nullptr;
  DWORD bytes = 0;
  if (::WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, session, WTSSessionInfoEx, &buffer, &bytes)) {
    const auto* info = reinterpret_cast<const WTSINFOEXW*>(buffer);
    const bool valid = bytes >= sizeof(WTSINFOEXW) && info->Level == 1;
    const bool locked = valid && info->Data.WTSInfoExLevel1.SessionFlags == WTS_SESSIONSTATE_LOCK;
    ::WTSFreeMemory(buffer);
    if (valid) return locked;
  }
  HDESK desktop = ::OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
  if (!desktop) return false;
  wchar_t name[64]{};
  const bool locked = ::GetUserObjectInformationW(desktop, UOI_NAME, name, sizeof(name), nullptr) &&
                      ::CompareStringOrdinal(name, -1, L"Winlogon", -1, TRUE) == CSTR_EQUAL;
  ::CloseDesktop(desktop);
  return locked;
}

}  // namespace

EncodableList Catalog() {
  Apartment com;
  if (!com) return {};
  ComPtr<IWICImagingFactory> wic;
  ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&wic));
  EncodableList result;
  for (const auto& app : Scan()) {
    if (result.size() == 500) break;
    EncodableMap entry{{V("appId"), EncodableValue(app.id)}, {V("name"), EncodableValue(Utf8(app.name))}};
    auto icon = IconPng(app.item.Get(), wic.Get());
    if (!icon.empty()) entry[V("iconPng")] = EncodableValue(std::move(icon));
    result.emplace_back(std::move(entry));
  }
  return result;
}

Outcome Launch(const std::string& app_id, const std::function<bool()>& authorized) {
  Apartment com;
  DWORD session = 0;
  if (!com || !::ProcessIdToSessionId(::GetCurrentProcessId(), &session) || session == 0) {
    return {"", "launch_failed"};
  }
  const auto apps = Scan();
  const auto found = std::find_if(apps.begin(), apps.end(), [&](const App& a) { return a.id == app_id; });
  if (found == apps.end()) return {"", "app_not_found"};
  const bool locked = Locked(session);
  bool ok = false;
  if (found->packaged) {
    ComPtr<IApplicationActivationManager> activator;
    DWORD pid = 0;
    if (SUCCEEDED(::CoCreateInstance(CLSID_ApplicationActivationManager, nullptr, CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&activator))) && authorized()) {
      ok = SUCCEEDED(activator->ActivateApplication(found->location.c_str(), nullptr, AO_NONE, &pid));
    }
  } else if (authorized()) {
    SHELLEXECUTEINFOW launch{};
    launch.cbSize = sizeof(launch);
    launch.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
    launch.lpFile = found->location.c_str();
    launch.nShow = SW_SHOWNORMAL;
    ok = ::ShellExecuteExW(&launch);
  }
  return ok ? Outcome{locked ? "launched_locked" : "launched", ""} : Outcome{"", "launch_failed"};
}

}  // namespace openremote_native::remote_apps
