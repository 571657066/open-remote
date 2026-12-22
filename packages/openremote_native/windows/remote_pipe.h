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

// Blocking reads and writes on a pipe opened with FILE_FLAG_OVERLAPPED, so
// one thread can wait in a read while another writes (synchronous handles
// serialise the two, and the link deadlocks).
#ifndef OPENREMOTE_NATIVE_REMOTE_PIPE_H_
#define OPENREMOTE_NATIVE_REMOTE_PIPE_H_

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <cstddef>
#include <cstdint>

namespace openremote_native {

inline bool OverlappedTransfer(HANDLE pipe, uint8_t* data, size_t size, bool write) {
  OVERLAPPED ov{};
  ov.hEvent = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!ov.hEvent) return false;
  bool ok = true;
  while (size > 0 && ok) {
    ::ResetEvent(ov.hEvent);
    DWORD done = 0;
    const DWORD chunk = static_cast<DWORD>(size > (1u << 30) ? (1u << 30) : size);
    BOOL started = write ? ::WriteFile(pipe, data, chunk, nullptr, &ov) : ::ReadFile(pipe, data, chunk, nullptr, &ov);
    if (!started && ::GetLastError() != ERROR_IO_PENDING) {
      ok = false;
      break;
    }
    if (!::GetOverlappedResult(pipe, &ov, &done, TRUE) || done == 0) {
      ok = false;
      break;
    }
    data += done;
    size -= done;
  }
  ::CloseHandle(ov.hEvent);
  return ok;
}

inline bool PipeRead(HANDLE pipe, uint8_t* data, size_t size) { return OverlappedTransfer(pipe, data, size, false); }
inline bool PipeWrite(HANDLE pipe, const uint8_t* data, size_t size) {
  return OverlappedTransfer(pipe, const_cast<uint8_t*>(data), size, true);
}

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_REMOTE_PIPE_H_
