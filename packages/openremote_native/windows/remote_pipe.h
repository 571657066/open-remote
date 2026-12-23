// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
