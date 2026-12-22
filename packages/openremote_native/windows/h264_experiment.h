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

#pragma once

#include <share.h>
#include <windows.h>

#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <mutex>
#include <string>
#include <string_view>

namespace openremote_native::media_internal {

enum class H264Backend { Default, Mft, Amf, Ffmpeg };

inline H264Backend RequestedH264Backend() {
  wchar_t value[16]{};
  const auto length = ::GetEnvironmentVariableW(L"OPENREMOTE_H264_ENCODER", value, 16);
  if (!length || length >= 16) return H264Backend::Default;
  const std::wstring_view name(value, length);
  if (name == L"mft") return H264Backend::Mft;
  if (name == L"amf") return H264Backend::Amf;
  if (name == L"ffmpeg") return H264Backend::Ffmpeg;
  return H264Backend::Default;
}

inline int H264Level(int width, int height, int fps, int bitrate) {
  // H.264 Annex A, allowing for the padded macroblock rows at 1080p.
  const int64_t blocks = ((width + 15) / 16) * int64_t((height + 15) / 16);
  if (blocks <= 8704 && blocks * fps <= 522240 && bitrate <= 62500000) return 42;
  if (blocks <= 36864 && blocks * fps <= 2073600 && bitrate <= 300000000) return 52;
  return 62;
}

inline std::wstring H264TracePath(const wchar_t* prefix, const wchar_t* suffix) {
  wchar_t directory[MAX_PATH]{};
  const DWORD length = ::GetEnvironmentVariableW(L"OPENREMOTE_TRACE", directory, MAX_PATH);
  if (!length || length >= MAX_PATH) return {};
  return std::wstring(directory, length) + L"\\" + prefix + std::to_wstring(::GetCurrentProcessId()) + suffix;
}

inline unsigned H264NalFlags(const uint8_t* data, size_t size) {
  unsigned flags = 0;
  for (size_t i = 0; i + 3 < size; ++i) {
    if (data[i] || data[i + 1] || data[i + 2] != 1) continue;
    switch (data[i + 3] & 31) {
      case 5: flags |= 1; break;
      case 7: flags |= 2; break;
      case 8: flags |= 4; break;
    }
  }
  return flags;
}

inline void LogH264Experiment(const char* format, ...) {
  if (RequestedH264Backend() == H264Backend::Default) return;
  static const auto path = H264TracePath(L"encoder100-", L".log");
  if (path.empty()) return;
  static std::mutex mutex;
  std::lock_guard<std::mutex> lock(mutex);
  if (FILE* file = ::_wfsopen(path.c_str(), L"a", _SH_DENYNO)) {
    va_list args;
    va_start(args, format);
    std::vfprintf(file, format, args);
    va_end(args);
    std::fputc('\n', file);
    std::fclose(file);
  }
}

}  // namespace openremote_native::media_internal
