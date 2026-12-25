// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

#include "remote_codec_tools.h"

#include <winsock2.h>
#include <windows.h>
#include <ole2.h>

#include <d3d11.h>
#include <dxgi1_2.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>

#include <algorithm>
#include <string>
#include <vector>

#include "remote_channel_internal.h"
#include "remote_media.h"
#include "remote_media_internal.h"

namespace openremote_native {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
using media_internal::Foundation;

namespace {

constexpr wchar_t kPackagesRegPath[] =
    L"Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\CurrentVersion\\AppModel\\Repository\\Packages";

DWORD OsBuildNumber() {
  using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
  if (!ntdll) return 0;
  auto fn = reinterpret_cast<RtlGetVersionFn>(::GetProcAddress(ntdll, "RtlGetVersion"));
  if (!fn) return 0;
  RTL_OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  if (fn(&info) != 0) return 0;
  return info.dwBuildNumber;
}

bool RegistryHasKeyStartingWith(HKEY root, const std::wstring& prefix) {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(root, kPackagesRegPath, 0, KEY_READ, &key) != ERROR_SUCCESS) return false;
  bool found = false;
  wchar_t name[256];
  for (DWORD index = 0;; ++index) {
    DWORD len = ARRAYSIZE(name);
    const LONG rc = ::RegEnumKeyExW(key, index, name, &len, nullptr, nullptr, nullptr, nullptr);
    if (rc != ERROR_SUCCESS) break;
    const std::wstring value(name, len);
    if (value.rfind(prefix, 0) == 0) {
      found = true;
      break;
    }
  }
  ::RegCloseKey(key);
  return found;
}

bool HevcExtensionPackageInstalled() {
  const std::wstring prefix = L"Microsoft.HEVCVideoExtension_";
  if (RegistryHasKeyStartingWith(HKEY_CURRENT_USER, prefix)) return true;
  return RegistryHasKeyStartingWith(HKEY_LOCAL_MACHINE, prefix);
}

int EnumDecoderCount(const GUID& subtype, bool hardware_only) {
  MFT_REGISTER_TYPE_INFO output{MFMediaType_Video, subtype};
  IMFActivate** list = nullptr;
  UINT32 count = 0;
  DWORD flags = MFT_ENUM_FLAG_SYNCMFT | MFT_ENUM_FLAG_LOCALMFT | MFT_ENUM_FLAG_SORTANDFILTER;
  if (hardware_only) flags |= MFT_ENUM_FLAG_HARDWARE;
  if (FAILED(::MFTEnumEx(MFT_CATEGORY_VIDEO_DECODER, flags, &output, nullptr, &list, &count))) {
    return 0;
  }
  for (UINT32 i = 0; i < count; ++i) list[i]->Release();
  ::CoTaskMemFree(list);
  return static_cast<int>(count);
}

bool DxvaFormatSupported(ID3D11Device* d3d, const GUID& profile, DXGI_FORMAT format) {
  if (!d3d) return false;
  ComPtr<ID3D11VideoDevice> video;
  BOOL ok = FALSE;
  if (FAILED(d3d->QueryInterface(IID_PPV_ARGS(&video)))) return false;
  return SUCCEEDED(video->CheckVideoDecoderFormat(&profile, format, &ok)) && ok != FALSE;
}

std::string VendorKey(uint32_t vendor_id) {
  switch (vendor_id) {
    case 0x10DE: return "nvidia";
    case 0x1002: return "amd";
    case 0x8086: return "intel";
    default: return "other";
  }
}

EncodableMap CodecStatusMap(bool supported, bool hardware, int mft_count, int hw_mft_count, bool dxva) {
  return EncodableMap{
      {EncodableValue("supported"), EncodableValue(supported)},
      {EncodableValue("hardware"), EncodableValue(hardware)},
      {EncodableValue("mftCount"), EncodableValue(mft_count)},
      {EncodableValue("hwMftCount"), EncodableValue(hw_mft_count)},
      {EncodableValue("dxva"), EncodableValue(dxva)},
  };
}

EncodableMap ProbeVideoCodecsInternal() {
  Foundation foundation;
  // Fresh probe each time so an HEVC decoder installed minutes ago is picked up
  // without restarting the app.
  VideoDecoder::ClearDecodeProbeCache();

  auto surfaces = VideoSurfaces::Create(nullptr);
  ID3D11Device* d3d = surfaces ? surfaces->device() : nullptr;

  // DXVA decode profiles (hardware capability of the GPU itself).
  constexpr GUID dxvaH264VldNoFgt{0x1b81be68, 0xa0c7, 0x11d3, {0xb9, 0x84, 0x00, 0xc0, 0x4f, 0x2e, 0x73, 0xc5}};
  constexpr GUID dxvaHevcMain{0x5b11d51b, 0x2f4c, 0x4452, {0xbc, 0xc3, 0x09, 0xf2, 0xa1, 0x16, 0x0c, 0xc0}};
  constexpr GUID dxvaAv1Main{0xb8be4ccb, 0xcf53, 0x46ba, {0x8d, 0x59, 0xd6, 0xb8, 0xa6, 0xda, 0x5d, 0x2a}};
  const GUID& subtypeH264 = MFVideoFormat_H264;
  const GUID& subtypeHevc = MFVideoFormat_HEVC;
  const GUID& subtypeAv1 = MFVideoFormat_AV1;

  const bool dxva_h264 = DxvaFormatSupported(d3d, dxvaH264VldNoFgt, DXGI_FORMAT_NV12);
  const bool dxva_hevc = DxvaFormatSupported(d3d, dxvaHevcMain, DXGI_FORMAT_NV12);
  const bool dxva_av1 = DxvaFormatSupported(d3d, dxvaAv1Main, DXGI_FORMAT_NV12);

  const int h264_mft = EnumDecoderCount(subtypeH264, false);
  const int h264_hw_mft = EnumDecoderCount(subtypeH264, true);
  const int h265_mft = EnumDecoderCount(subtypeHevc, false);
  const int h265_hw_mft = EnumDecoderCount(subtypeHevc, true);
  const int av1_mft = EnumDecoderCount(subtypeAv1, false);
  const int av1_hw_mft = EnumDecoderCount(subtypeAv1, true);

  const bool dec_h264 = surfaces != nullptr && (dxva_h264 || h264_mft > 0 || h264_hw_mft > 0);
  const bool dec_h265 = VideoDecoder::CanDecodeHevc(surfaces.get());
  const bool dec_av1 = surfaces != nullptr && VideoDecoder::CanDecodeAv1(surfaces.get());

  const bool enc_h264 = CanEncodeH264();
  const bool enc_h265 = CanEncodeHevc();
  const bool enc_av1 = CanEncodeAv1();
  const bool listed_h264 = ListsGpuEncoder(false);
  const bool listed_hevc = ListsGpuEncoder(true);

  const GpuAdapterInfo gpu = QueryGpuAdapterInfo();

  EncodableList gpu_names;
  {
    ComPtr<IDXGIFactory1> factory;
    if (SUCCEEDED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) {
      for (UINT i = 0;; ++i) {
        ComPtr<IDXGIAdapter1> adapter;
        if (FAILED(factory->EnumAdapters1(i, &adapter))) break;
        DXGI_ADAPTER_DESC1 desc{};
        if (FAILED(adapter->GetDesc1(&desc)) || (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) continue;
        std::wstring name(desc.Description);
        // Trim trailing spaces.
        while (!name.empty() && (name.back() == L' ' || name.back() == 0)) name.pop_back();
        if (!name.empty()) gpu_names.emplace_back(channel_internal::Utf8(name));
      }
    }
  }
  if (gpu_names.empty() && !gpu.name.empty()) gpu_names.emplace_back(gpu.name);

  const bool hevc_pkg = HevcExtensionPackageInstalled();

  EncodableMap encode{
      {EncodableValue("h264"),
       EncodableValue(EncodableMap{{EncodableValue("supported"), EncodableValue(enc_h264)},
                                   {EncodableValue("listed"), EncodableValue(listed_h264)}})},
      {EncodableValue("h265"),
       EncodableValue(EncodableMap{{EncodableValue("supported"), EncodableValue(enc_h265)},
                                   {EncodableValue("listed"), EncodableValue(listed_hevc)}})},
      {EncodableValue("av1"),
       EncodableValue(EncodableMap{{EncodableValue("supported"), EncodableValue(enc_av1)},
                                   {EncodableValue("listed"), EncodableValue(enc_av1)}})},
  };

  EncodableMap decode{
      {EncodableValue("h264"),
       EncodableValue(CodecStatusMap(dec_h264, dxva_h264 || h264_hw_mft > 0, h264_mft, h264_hw_mft, dxva_h264))},
      {EncodableValue("h265"),
       EncodableValue(CodecStatusMap(dec_h265, dxva_hevc && dec_h265, h265_mft, h265_hw_mft, dxva_hevc))},
      {EncodableValue("av1"),
       EncodableValue(CodecStatusMap(dec_av1, dxva_av1 && dec_av1, av1_mft, av1_hw_mft, dxva_av1))},
  };

  return EncodableMap{
      {EncodableValue("osBuild"), EncodableValue(static_cast<int>(OsBuildNumber()))},
      {EncodableValue("gpuNames"), EncodableValue(gpu_names)},
      {EncodableValue("gpuVendor"), EncodableValue(VendorKey(gpu.vendor_id))},
      {EncodableValue("driverVersion"), EncodableValue(gpu.driver_version)},
      {EncodableValue("hevcExtensionInstalled"), EncodableValue(hevc_pkg)},
      {EncodableValue("encode"), EncodableValue(encode)},
      {EncodableValue("decode"), EncodableValue(decode)},
  };
}

std::wstring Base64(const std::vector<uint8_t>& data) {
  static const char* table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  out.reserve((data.size() + 2) / 3 * 4);
  for (size_t i = 0; i < data.size(); i += 3) {
    uint32_t v = static_cast<uint32_t>(data[i]) << 16;
    if (i + 1 < data.size()) v |= static_cast<uint32_t>(data[i + 1]) << 8;
    if (i + 2 < data.size()) v |= static_cast<uint32_t>(data[i + 2]);
    out.push_back(table[(v >> 18) & 63]);
    out.push_back(table[(v >> 12) & 63]);
    out.push_back(i + 1 < data.size() ? table[(v >> 6) & 63] : '=');
    out.push_back(i + 2 < data.size() ? table[v & 63] : '=');
  }
  std::wstring wide(out.begin(), out.end());
  return wide;
}

std::wstring BuildHevcInstallScript(bool reinstall) {
  const std::string script = R"ORPS($ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$build = __BUILD__

function Run-HevcInstall {
  param([int]$build, [int]$reinstall = 0)
  $body = "type=ProductId&url=9N4WGH0Z6VHQ&ring=Retail&lang=zh-CN"
  try {
    $resp = Invoke-WebRequest -Uri "https://store.rg-adguard.net/api/GetFiles" -Method POST -Body $body -ContentType "application/x-www-form-urlencoded" -Headers @{ "Origin" = "https://store.rg-adguard.net"; "Referer" = "https://store.rg-adguard.net/" } -UseBasicParsing -TimeoutSec 45
  } catch { return 11 }

  $foundLinks = [regex]::Matches($resp.Content, 'href="([^"]+)"[^>]*>([^<]*Microsoft\.HEVCVideoExtension[^<]*\.(?:msixbundle|appxbundle))</a>')
  if ($foundLinks.Count -eq 0) { return 12 }
  $items = @()
  foreach ($m in $foundLinks) {
    $u = $m.Groups[1].Value.Replace('&amp;', '&')
    $n = $m.Groups[2].Value
    if ($n -match 'arm64' -or $n -match '_x86_') { continue }
    $verStr = ''
    if ($n -match '_(\d+\.\d+\.\d+\.\d+)_') { $verStr = $Matches[1] }
    $items += [pscustomobject]@{ Url = $u; Name = $n; Ver = $verStr }
  }
  $items = @($items | Sort-Object { try { [version]$_.Ver } catch { [version]'0.0.0.0' } } -Descending)
  $pick = $null
  if ($build -lt 22000) {
    $pick = $items | Where-Object { $_.Ver -eq '2.4.171.0' } | Select-Object -First 1
    if (-not $pick) { $pick = $items | Where-Object { $_.Ver -like '2.4.*' } | Select-Object -First 1 }
  }
  if (-not $pick) { $pick = $items | Select-Object -First 1 }
  if (-not $pick) { return 13 }

  $tmp = Join-Path $env:TEMP ("or-hevc-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp -Force | Out-Null
  $code = 18
  try {
    $dest = Join-Path $tmp $pick.Name
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    $downloaded = $false
    if (Test-Path $curl) {
      & $curl -sL -m 240 -o $dest $pick.Url | Out-Null
      if ($LASTEXITCODE -eq 0 -and (Test-Path $dest) -and (Get-Item $dest).Length -gt 100000) { $downloaded = $true }
    }
    if (-not $downloaded) {
      try {
        Invoke-WebRequest -Uri $pick.Url -OutFile $dest -UseBasicParsing -TimeoutSec 240
        if ((Test-Path $dest) -and (Get-Item $dest).Length -gt 100000) { $downloaded = $true }
      } catch {}
    }
    if (-not $downloaded) { $code = 14 }
    else {
      $sig = Get-AuthenticodeSignature $dest
      if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft') {
        $code = 15
      } else {
        $installed = $false
        if ($reinstall -eq 1) {
          # Uninstall only after the new package is downloaded and signature-verified.
          Get-AppxPackage -Name 'Microsoft.HEVCVideoExtension' -ErrorAction SilentlyContinue |
            Remove-AppxPackage -ErrorAction SilentlyContinue
          Start-Sleep -Seconds 1
        }
        try {
          Add-AppxPackage -Path $dest -ForceApplicationShutdown -ErrorAction Stop
          $installed = $true
        } catch {}
        if (-not $installed) {
          $zip = Join-Path $tmp 'bundle.zip'
          Copy-Item $dest $zip -Force
          $ext = Join-Path $tmp 'ext'
          try { Expand-Archive -Path $zip -DestinationPath $ext -Force -ErrorAction Stop } catch { $code = 16 }
          if ($code -ne 16) {
            $appxs = Get-ChildItem $ext -Recurse -Include *.appx, *.msix | Where-Object { $_.Name -match 'HEVCVideoExtension' -and $_.Name -notmatch 'arm64|_x86_|resources' }
            foreach ($a in $appxs) {
              try { Add-AppxPackage -Path $a.FullName -ForceApplicationShutdown -ErrorAction Stop; $installed = $true } catch {}
            }
          }
        }
        if (-not $installed -and $code -ne 16) {
          $code = 17
        } elseif ($installed) {
          Start-Sleep -Seconds 2
          $pkg = Get-AppxPackage -Name 'Microsoft.HEVCVideoExtension' -ErrorAction SilentlyContinue
          if ($pkg) { $code = 0 } else { $code = 18 }
        }
      }
    }
  } catch {
    $code = 19
  } finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
  return $code
}

$out = Run-HevcInstall -build $build -reinstall __REINSTALL__
$rc = [int](@($out)[-1])
if ($rc -eq 0) {
  Write-Output "OR_OK"
  exit 0
}
Write-Output "OR_ERR:$rc"
exit $rc
)ORPS";
  std::string numbered = script;
  const std::string placeholder = "__BUILD__";
  const auto pos = numbered.find(placeholder);
  if (pos != std::string::npos) numbered.replace(pos, placeholder.size(), std::to_string(OsBuildNumber()));
  const std::string reinstall_ph = "__REINSTALL__";
  const auto rpos = numbered.find(reinstall_ph);
  if (rpos != std::string::npos) numbered.replace(rpos, reinstall_ph.size(), reinstall ? "1" : "0");
  return channel_internal::Wide(numbered);
}

std::string Utf8LossyTail(const std::string& raw, size_t limit = 900) {
  std::string trimmed = raw;
  if (trimmed.size() > limit * 4) trimmed = trimmed.substr(trimmed.size() - limit * 4);
  const int needed = ::MultiByteToWideChar(CP_UTF8, 0, trimmed.data(), static_cast<int>(trimmed.size()), nullptr, 0);
  if (needed <= 0) return "";
  std::wstring w(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, trimmed.data(), static_cast<int>(trimmed.size()), w.data(), needed);
  for (auto& ch : w) {
    if (ch == L'\r' || ch == L'\n') ch = L' ';
  }
  if (w.size() > limit) w = w.substr(w.size() - limit);
  return channel_internal::Utf8(w);
}

std::string RunPowerShellScript(const std::wstring& script, int timeout_ms, bool* timed_out) {
  *timed_out = false;
  wchar_t ps_path[MAX_PATH];
  const DWORD sys_len = ::GetSystemDirectoryW(ps_path, MAX_PATH);
  std::wstring exe = (sys_len > 0 ? std::wstring(ps_path, sys_len) : L"C:\\Windows\\System32") +
                     L"\\WindowsPowerShell\\v1.0\\powershell.exe";

  std::vector<uint8_t> utf16le;
  utf16le.reserve(script.size() * 2);
  for (wchar_t ch : script) {
    utf16le.push_back(static_cast<uint8_t>(ch & 0xFF));
    utf16le.push_back(static_cast<uint8_t>((ch >> 8) & 0xFF));
  }

  SECURITY_ATTRIBUTES sa{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  HANDLE out_read = nullptr, out_write = nullptr;
  if (!::CreatePipe(&out_read, &out_write, &sa, 0)) return "pipe failed";
  ::SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = nullptr;
  si.hStdOutput = out_write;
  si.hStdError = out_write;
  PROCESS_INFORMATION pi{};
  std::wstring cmd = L"\"" + exe + L"\" -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + Base64(utf16le);
  std::vector<wchar_t> cmd_buf(cmd.begin(), cmd.end());
  cmd_buf.push_back(L'\0');

  const BOOL ok = ::CreateProcessW(exe.c_str(), cmd_buf.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW,
                                   nullptr, nullptr, &si, &pi);
  ::CloseHandle(out_write);
  if (!ok) {
    ::CloseHandle(out_read);
    return "powershell launch failed";
  }
  ::CloseHandle(pi.hThread);

  std::string output;
  auto drain = [&]() {
    for (;;) {
      DWORD avail = 0;
      if (!::PeekNamedPipe(out_read, nullptr, 0, nullptr, &avail, nullptr) || avail == 0) break;
      char buf[4096];
      const DWORD want = (std::min)(avail, static_cast<DWORD>(sizeof(buf)));
      DWORD got = 0;
      if (!::ReadFile(out_read, buf, want, &got, nullptr) || got == 0) break;
      if (output.size() < 131072) output.append(buf, got);
    }
  };

  const DWORD start = ::GetTickCount();
  bool finished = false;
  for (;;) {
    drain();
    if (::WaitForSingleObject(pi.hProcess, 200) == WAIT_OBJECT_0) {
      finished = true;
      break;
    }
    if (::GetTickCount() - start > static_cast<DWORD>(timeout_ms)) {
      *timed_out = true;
      ::TerminateProcess(pi.hProcess, 1);
      ::WaitForSingleObject(pi.hProcess, 3000);
      break;
    }
  }
  ::Sleep(80);
  drain();
  DWORD code = 1;
  if (finished) ::GetExitCodeProcess(pi.hProcess, &code);
  ::CloseHandle(pi.hProcess);
  ::CloseHandle(out_read);
  if (*timed_out) return "timeout\n" + output;
  return output;
}

}  // namespace

flutter::EncodableMap ProbeVideoCodecs() {
  return ProbeVideoCodecsInternal();
}

flutter::EncodableMap InstallHevcDecoder(bool reinstall) {
  bool timed_out = false;
  const std::string raw = RunPowerShellScript(BuildHevcInstallScript(reinstall), 300000, &timed_out);

  // Give the AppX deployment service a moment to register the COM activators,
  // then re-probe decoders from scratch.
  ::Sleep(1000);
  EncodableMap support = ProbeVideoCodecsInternal();
  bool decoder_ok = false;
  if (const auto* decode_val = [&]() -> const EncodableValue* {
        auto it = support.find(EncodableValue("decode"));
        return it != support.end() ? &it->second : nullptr;
      }()) {
    if (const auto* decode_map = std::get_if<EncodableMap>(&*decode_val)) {
      auto it = decode_map->find(EncodableValue("h265"));
      if (it != decode_map->end()) {
        if (const auto* item = std::get_if<EncodableMap>(&it->second)) {
          auto ok_it = item->find(EncodableValue("supported"));
          if (ok_it != item->end()) {
            if (const auto* b = std::get_if<bool>(&ok_it->second)) decoder_ok = *b;
          }
        }
      }
    }
  }

  std::string error_code;
  if (timed_out) error_code = "timeout";
  else if (!decoder_ok) {
    if (raw.find("OR_ERR:") != std::string::npos) {
      const auto pos = raw.rfind("OR_ERR:");
      std::string digits = raw.substr(pos + 7, 8);
      digits = digits.substr(0, digits.find_first_not_of("0123456789"));
      error_code = "hevc_" + digits;
    } else {
      error_code = "hevc_install_failed";
    }
  }

  EncodableMap result{
      {EncodableValue("installOk"), EncodableValue(decoder_ok)},
      {EncodableValue("decoderReady"), EncodableValue(decoder_ok)},
      {EncodableValue("support"), EncodableValue(support)},
  };
  if (!error_code.empty()) {
    result.emplace(EncodableValue("error"), EncodableValue(error_code));
    result.emplace(EncodableValue("detail"), EncodableValue(Utf8LossyTail(raw)));
  }
  return result;
}

}  // namespace openremote_native
