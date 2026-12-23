// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

#include "linux_audio.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace openremote_linux {

namespace {

// Minimal libopus (BSD-3-Clause) C ABI loaded via dlopen("libopus.so.0").
struct OpusEncoder;
constexpr int kOpusAppRestrictedLowdelay = 2051;
constexpr int kOpusSetBitrateRequest = 4002;
constexpr int kOpusRate = 48000;
constexpr int kOpusChannels = 2;
constexpr int kOpusFrameSamples = 960;  // 20 ms at 48 kHz
constexpr size_t kPcmFrameBytes = kOpusFrameSamples * kOpusChannels * sizeof(int16_t);

struct OpusApi {
  void* lib = nullptr;
  OpusEncoder* (*create)(int32_t fs, int channels, int application, int* error) = nullptr;
  int (*ctl)(OpusEncoder* st, int request, ...) = nullptr;
  int32_t (*encode)(OpusEncoder* st, const int16_t* pcm, int frame_size, unsigned char* data, int32_t max_bytes) = nullptr;
  void (*destroy)(OpusEncoder* st) = nullptr;

  bool Load() {
    for (const char* name : {"libopus.so.0", "libopus.so"}) {
      lib = ::dlopen(name, RTLD_NOW | RTLD_LOCAL);
      if (lib) break;
    }
    if (!lib) return false;
    create = reinterpret_cast<decltype(create)>(::dlsym(lib, "opus_encoder_create"));
    ctl = reinterpret_cast<decltype(ctl)>(::dlsym(lib, "opus_encoder_ctl"));
    encode = reinterpret_cast<decltype(encode)>(::dlsym(lib, "opus_encode"));
    destroy = reinterpret_cast<decltype(destroy)>(::dlsym(lib, "opus_encoder_destroy"));
    if (!create || !ctl || !encode || !destroy) {
      ::dlclose(lib);
      lib = nullptr;
      return false;
    }
    return true;
  }

  ~OpusApi() {
    if (lib) ::dlclose(lib);
  }
};

std::string FindExecutable(const char* name) {
  const char* path = std::getenv("PATH");
  if (!path) return {};
  std::string_view sv(path);
  while (!sv.empty()) {
    const size_t pos = sv.find(':');
    std::string dir(pos == std::string_view::npos ? sv : sv.substr(0, pos));
    if (!dir.empty()) {
      std::string full = dir + "/" + name;
      if (::access(full.c_str(), X_OK) == 0) return full;
    }
    if (pos == std::string_view::npos) break;
    sv.remove_prefix(pos + 1);
  }
  return {};
}

// Spawns parec (PulseAudio / PipeWire-pulse) or pw-cat (PipeWire) outputting 48kHz stereo s16le PCM.
bool SpawnAudioReader(pid_t& out_pid, int& out_fd, std::string& out_tool) {
  std::string prog;
  std::vector<std::string> args;
  if (const std::string parec = FindExecutable("parec"); !parec.empty()) {
    prog = parec;
    out_tool = "parec";
    args = {
        prog,
        "--raw",
        "--format=s16le",
        "--rate=48000",
        "--channels=2",
        "--latency-msec=20",
        "--process-time-msec=10",
        "--device=@DEFAULT_MONITOR@",
    };
  } else if (const std::string pw = FindExecutable("pw-cat"); !pw.empty()) {
    prog = pw;
    out_tool = "pw-cat";
    args = {
        prog,
        "--record",
        "--raw",
        "--media-type",
        "Audio",
        "--format",
        "s16",
        "--rate",
        "48000",
        "--channels",
        "2",
        "-P",
        "stream.capture.sink=true",
        "-",
    };
  } else {
    return false;
  }

  int pipefd[2]{-1, -1};
  if (::pipe(pipefd) != 0) return false;

  const pid_t pid = ::fork();
  if (pid < 0) {
    ::close(pipefd[0]);
    ::close(pipefd[1]);
    return false;
  }
  if (pid == 0) {
    ::close(pipefd[0]);
    ::dup2(pipefd[1], STDOUT_FILENO);
    ::close(pipefd[1]);
    const int devnull = ::open("/dev/null", O_RDWR);
    if (devnull >= 0) {
      ::dup2(devnull, STDIN_FILENO);
      ::dup2(devnull, STDERR_FILENO);
      ::close(devnull);
    }
    std::vector<char*> argv;
    argv.reserve(args.size() + 1);
    for (auto& a : args) argv.push_back(a.data());
    argv.push_back(nullptr);
    ::execv(prog.c_str(), argv.data());
    ::_exit(127);
  }
  ::close(pipefd[1]);
  out_pid = pid;
  out_fd = pipefd[0];
  return true;
}

bool ReadExactly(int fd, uint8_t* dst, size_t n, const std::atomic<bool>& stop) {
  size_t got = 0;
  while (got < n && !stop.load(std::memory_order_acquire)) {
    const ssize_t r = ::read(fd, dst + got, n - got);
    if (r < 0) {
      if (errno == EINTR) continue;
      return false;
    }
    if (r == 0) return false;
    got += static_cast<size_t>(r);
  }
  return got == n;
}

}  // namespace

struct LinuxAudioCapture::Impl {
  std::atomic<bool> stop{false};
  std::atomic<pid_t> child_pid{-1};
  std::thread worker;
  bool started = false;

  void KillChild() {
    const pid_t pid = child_pid.exchange(-1, std::memory_order_acq_rel);
    if (pid > 0) {
      ::kill(pid, SIGTERM);
      int status = 0;
      for (int i = 0; i < 10; ++i) {
        if (::waitpid(pid, &status, WNOHANG) == pid) return;
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
      }
      ::kill(pid, SIGKILL);
      ::waitpid(pid, &status, 0);
    }
  }

  void Run(Callback on_packet) {
    OpusApi opus;
    if (!opus.Load()) {
      std::fprintf(stderr, "linux_audio: libopus.so.0 unavailable; audio disabled\n");
      return;
    }
    int err = 0;
    OpusEncoder* enc = opus.create(kOpusRate, kOpusChannels, kOpusAppRestrictedLowdelay, &err);
    if (!enc || err != 0) {
      std::fprintf(stderr, "linux_audio: opus_encoder_create failed (%d)\n", err);
      return;
    }
    opus.ctl(enc, kOpusSetBitrateRequest, 128000);

    std::vector<int16_t> pcm(kOpusFrameSamples * kOpusChannels);
    std::vector<uint8_t> packet(1500);
    int failures = 0;

    while (!stop.load(std::memory_order_acquire) && failures < 5) {
      pid_t pid = -1;
      int fd = -1;
      std::string tool;
      if (!SpawnAudioReader(pid, fd, tool)) {
        std::fprintf(stderr, "linux_audio: neither parec nor pw-cat found; audio disabled\n");
        break;
      }
      child_pid.store(pid, std::memory_order_release);
      std::fprintf(stderr, "linux_audio: started %s -> libopus 48kHz stereo 20ms\n", tool.c_str());

      uint64_t packets = 0;
      while (!stop.load(std::memory_order_acquire)) {
        if (!ReadExactly(fd, reinterpret_cast<uint8_t*>(pcm.data()), kPcmFrameBytes, stop)) break;
        const int32_t encoded =
            opus.encode(enc, pcm.data(), kOpusFrameSamples, packet.data(), static_cast<int32_t>(packet.size()));
        if (encoded > 0) {
          on_packet(packet.data(), static_cast<size_t>(encoded));
          ++packets;
        }
      }
      ::close(fd);
      KillChild();
      if (stop.load(std::memory_order_acquire)) break;
      failures = (packets > 250) ? 0 : (failures + 1);
      std::this_thread::sleep_for(std::chrono::seconds(1));
    }

    opus.destroy(enc);
  }
};

LinuxAudioCapture::LinuxAudioCapture() : impl_(new Impl()) {}
LinuxAudioCapture::~LinuxAudioCapture() {
  Stop();
  delete impl_;
}

bool LinuxAudioCapture::Available() {
  OpusApi opus;
  return opus.Load() && (!FindExecutable("parec").empty() || !FindExecutable("pw-cat").empty());
}

bool LinuxAudioCapture::Start(Callback on_packet) {
  Stop();
  impl_->stop.store(false, std::memory_order_release);
  impl_->worker = std::thread([this, on_packet = std::move(on_packet)]() mutable {
    impl_->Run(std::move(on_packet));
  });
  impl_->started = true;
  return true;
}

void LinuxAudioCapture::Stop() {
  if (!impl_ || !impl_->started) return;
  impl_->stop.store(true, std::memory_order_release);
  impl_->KillChild();
  if (impl_->worker.joinable()) impl_->worker.join();
  impl_->started = false;
}

}  // namespace openremote_linux
