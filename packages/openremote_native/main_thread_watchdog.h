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

#include <atomic>
#include <chrono>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <utility>

#ifdef _WIN32
#include <windows.h>
#include <dbghelp.h>
#include <psapi.h>
#include <shlobj.h>
#else
#include <glib.h>
#include <dlfcn.h>
#include <pthread.h>
#include <signal.h>
#include <sys/resource.h>
#include <sys/uio.h>
#include <ucontext.h>
#include <unistd.h>
#endif

namespace or_log {
namespace fs = std::filesystem;
using namespace std::chrono;
inline std::atomic<bool> asleep{false};
inline std::atomic<bool> pending{false};
inline std::atomic<int64_t> acknowledged{0};

inline fs::path Directory() {
#ifdef _WIN32
  wchar_t root[MAX_PATH]{};
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, 0, root))) return {};
  return fs::path(root) / "OpenRemote" / "logs";
#else
  const char* state = g_getenv("XDG_STATE_HOME");
  const auto base = state && *state ? fs::path(state) : fs::path(g_get_home_dir()) / ".local" / "state";
  return base / "openremote" / "logs";
#endif
}

inline int64_t Millis() {
  return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

inline std::string Timestamp(bool day = false, system_clock::time_point now = system_clock::now()) {
  const auto sec = system_clock::to_time_t(now);
  std::tm utc{};
#ifdef _WIN32
  gmtime_s(&utc, &sec);
#else
  gmtime_r(&sec, &utc);
#endif
  char date[32]{};
  std::strftime(date, sizeof(date), day ? "%Y%m%d" : "%Y-%m-%dT%H:%M:%S", &utc);
  if (day) return date;
  const auto ms = duration_cast<milliseconds>(now.time_since_epoch()).count() % 1000;
  return std::string(date) + "." + std::to_string(1000 + ms).substr(1) + "Z";
}

inline fs::path Rotate(const std::string& name, uintmax_t limit) {
  const auto dir = Directory();
  if (dir.empty()) return {};
  std::error_code ec;
  fs::create_directories(dir, ec);
  const auto path = dir / name;
  const auto size = fs::file_size(path, ec);
  if (!ec && size >= limit) {
    auto prev = path;
    prev.replace_extension(".1" + path.extension().string());
    fs::rename(path, prev, ec);
  }
  return path;
}

#ifdef _WIN32
inline const char* platform = "native-win";
inline auto Pid() { return GetCurrentProcessId(); }
inline void Capture(HANDLE thread, std::ofstream& out) {
#if defined(_M_X64)
  CONTEXT ctx{};
  ctx.ContextFlags = CONTEXT_FULL;
  if (SuspendThread(thread) == DWORD(-1)) return;
  const auto ok = GetThreadContext(thread, &ctx);
  ResumeThread(thread);
  if (!ok) return;
  // Never invoke DbgHelp with a suspended thread holding loader locks.
  STACKFRAME64 frame{};
  frame.AddrPC.Offset = ctx.Rip;
  frame.AddrStack.Offset = ctx.Rsp;
  frame.AddrFrame.Offset = ctx.Rbp;
  frame.AddrPC.Mode = frame.AddrStack.Mode = frame.AddrFrame.Mode = AddrModeFlat;
  HANDLE process = GetCurrentProcess();
  static const BOOL initialized = SymInitialize(process, nullptr, TRUE);
  for (int i = 0; i < 48 && frame.AddrPC.Offset; ++i) {
    MEMORY_BASIC_INFORMATION region{};
    if (!VirtualQuery(reinterpret_cast<void*>(frame.AddrPC.Offset), &region, sizeof(region))) break;
    char module[MAX_PATH]{};
    GetModuleBaseNameA(process, static_cast<HMODULE>(region.AllocationBase), module, MAX_PATH);
    out << "native+0x" << std::hex << frame.AddrPC.Offset -
        reinterpret_cast<DWORD64>(region.AllocationBase) << "\n" << module << "\n";
    if (!initialized || !StackWalk64(IMAGE_FILE_MACHINE_AMD64, process, thread,
        &frame, &ctx, nullptr, SymFunctionTableAccess64, SymGetModuleBase64, nullptr)) break;
  }
#else
  (void)thread;
  (void)out;
#endif
}
#else
inline const char* platform = "native-linux";
inline auto Pid() { return getpid(); }

// No allocation or symbol resolution in the signal handler. Read frame pairs
// through the kernel so a bad frame pointer cannot fault the UI thread.
inline uintptr_t addresses[48]{};
inline std::atomic<int> depth{0};
static_assert(std::atomic<int>::is_always_lock_free);
inline void Snapshot(int, siginfo_t*, void* raw) {
  if (depth.load() != -1) return;
  auto* ctx = static_cast<ucontext_t*>(raw);
#if defined(__x86_64__)
  addresses[0] = ctx->uc_mcontext.gregs[REG_RIP];
  uintptr_t fp = ctx->uc_mcontext.gregs[REG_RBP];
#elif defined(__aarch64__)
  addresses[0] = ctx->uc_mcontext.pc;
  uintptr_t fp = ctx->uc_mcontext.regs[29];
#else
  (void)ctx;
  uintptr_t fp = 0;
#endif
  int n = 1;
  while (fp && n < 48) {
    uintptr_t pair[2];
    iovec local{pair, sizeof(pair)}, remote{reinterpret_cast<void*>(fp), sizeof(pair)};
    if (process_vm_readv(getpid(), &local, 1, &remote, 1, 0) != sizeof(pair)) break;
    addresses[n++] = pair[1];
    if (pair[0] <= fp || pair[0] - fp > 1048576) break;
    fp = pair[0];
  }
  depth.store(n);
}

inline void Capture(pthread_t thread, std::ofstream& out) {
  struct sigaction action{};
  if (sigaction(SIGUSR2, nullptr, &action) != 0 || action.sa_sigaction != Snapshot ||
      depth.load() == -1) return;
  depth.store(-1);
  if (pthread_kill(thread, SIGUSR2)) return;
  for (int i = 0; i < 50 && depth.load() < 0; ++i) std::this_thread::sleep_for(milliseconds(2));
  for (int i = 0; i < depth.load(); ++i) {
    Dl_info info{};
    if (dladdr(reinterpret_cast<void*>(addresses[i]), &info)) {
      out << "native+0x" << std::hex << addresses[i] - reinterpret_cast<uintptr_t>(info.dli_fbase)
          << "\n" << (info.dli_sname ? info.dli_sname : "?") << "\n";
    }
  }
}
#endif

template<class Post>
void Start(Post post) {
#ifdef _WIN32
  HANDLE thread = OpenThread(THREAD_GET_CONTEXT | THREAD_SUSPEND_RESUME |
                            THREAD_QUERY_INFORMATION, FALSE, GetCurrentThreadId());
  if (!thread) return;
#else
  const auto thread = pthread_self();
  struct sigaction action{};
  if (!sigaction(SIGUSR2, nullptr, &action) && action.sa_handler == SIG_DFL) {
    action.sa_sigaction = Snapshot;
    action.sa_flags = SA_SIGINFO | SA_RESTART;
    sigemptyset(&action.sa_mask);
    sigaction(SIGUSR2, &action, nullptr);
  }
#endif
  std::thread([thread, post] {
#ifdef _WIN32
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
#else
    setpriority(PRIO_PROCESS, 0, 10);
#endif
    const auto start = Millis();
    auto previousTick = start, sent = start;
    auto wall = system_clock::now();
    bool warned = false, sampled = false;
    const auto pid = std::to_string(Pid());
    for (;;) {
      std::this_thread::sleep_for(milliseconds(500));
      const auto now = Millis();
      auto delay = now - sent;
      const auto current = system_clock::now();
      const bool reset = asleep.load() || now - previousTick > 1500 || current - wall > milliseconds(1500);
      wall = current;
      previousTick = now;
      if (reset) {
        sent = now;
        warned = sampled = false;
        continue;
      }
      auto record = [&](const char* ev, const char* level) {
        std::ofstream file(Rotate("native-" + pid + "-" + Timestamp(true) + ".jsonl",
                                  (4 << 20) - 512), std::ios::app);
        file << "{\"ts\":\"" << Timestamp() << "\",\"pid\":" << pid << ",\"monoMs\":" << now - start
             << ",\"sid\":\"-\",\"proc\":\"" << platform << "\",\"mod\":\"watchdog\",\"lvl\":\""
             << level << "\",\"ev\":\"" << ev << "\",\"kv\":{\"blockedMs\":" << delay << "}}\n";
      };
      if (!pending.load()) {
        delay = acknowledged.load() - sent;
        if (!warned && delay >= 1000) record("main_thread_stall", "WARN");
        if (warned || delay >= 1000) record("main_thread_recovered", "INFO");
        sent = now;
        warned = sampled = false;
        pending.store(true);
        post();
      } else {
        if (!warned && delay >= 1000) {
          warned = true;
          record("main_thread_stall", "WARN");
        }
        if (!sampled && delay >= 3000) {
          sampled = true;
          std::ofstream out(Directory() / ("hang-" + pid + "-" + std::to_string(now) + ".log"));
          if (out) Capture(thread, out);
        }
      }
    }
  }).detach();
}
}  // namespace or_log
