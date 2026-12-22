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

#include "remote_media.h"
#include "remote_media_internal.h"
#include "frame_timing.h"
#include "h264_color.h"
#include "remote_amd_amf.h"
#include "remote_ffmpeg.h"
#include "remote_nvenc.h"

#include <dxgi.h>
#include <mferror.h>
#include <share.h>
#include <wmcodecdsp.h>
#include <d3d11_1.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>
#include <optional>
#include <string_view>
#include <thread>
#include <utility>

namespace openremote_native {

using Microsoft::WRL::ComPtr;

namespace media_internal {

namespace {
bool IsAnnexB(const uint8_t* b, size_t n) { return n >= 4 && !b[0] && !b[1] && (b[2] == 1 || (!b[2] && b[3] == 1)); }
bool HasRandomAccessPicture(const uint8_t* data, size_t size, bool hevc) {
  for (size_t i = 0; i + 4 < size; ++i) {
    if (data[i] || data[i + 1] || data[i + 2] || data[i + 3] != 1) continue;
    const int type = hevc ? (data[i + 4] >> 1) & 63 : data[i + 4] & 31;
    if (hevc ? type >= 16 && type <= 21 : type == 5) return true;
  }
  return false;
}
bool EncoderExperimentEnabled(const wchar_t* name) {
  wchar_t value[2]{};
  return ::GetEnvironmentVariableW(name, value, 2) == 1 && value[0] == L'1';
}

constexpr auto kDirectOpenWatchdog = std::chrono::milliseconds(3000);
constexpr auto kDirectEncodeWatchdog = std::chrono::milliseconds(300);
constexpr auto kDirectControlWatchdog = std::chrono::milliseconds(300);

std::string ReadEnvUtf8(const char* name) {
  const DWORD needed = ::GetEnvironmentVariableA(name, nullptr, 0);
  if (needed == 0) return {};
  std::string out(needed, '\0');
  const DWORD got = ::GetEnvironmentVariableA(name, out.data(), needed);
  if (got == 0 || got >= needed) return {};
  out.resize(got);
  return out;
}

EncoderExperimentFlags ReadRuntimeEncoderFlags() {
  return ParseEncoderFlags({}, ReadEnvUtf8("OPENREMOTE_H264_ENCODER"));
}

std::string WideToUtf8Local(const wchar_t* text) {
  if (!text || !text[0]) return {};
  const int needed = ::WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (needed <= 1) return {};
  std::string out(static_cast<size_t>(needed - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text, -1, out.data(), needed, nullptr, nullptr);
  while (!out.empty() && (out.back() == ' ' || out.back() == '\t')) out.pop_back();
  return out;
}

std::string FormatDriverVersion(LARGE_INTEGER umd_version) {
  if (umd_version.QuadPart == 0) return {};
  char buf[64];
  std::snprintf(buf, sizeof(buf), "%u.%u.%u.%u",
                static_cast<unsigned>(HIWORD(umd_version.HighPart)),
                static_cast<unsigned>(LOWORD(umd_version.HighPart)),
                static_cast<unsigned>(HIWORD(umd_version.LowPart)),
                static_cast<unsigned>(LOWORD(umd_version.LowPart)));
  return buf;
}

bool DirectRuntimePresent(EncoderBackend backend) {
  if (backend == EncoderBackend::Amf) {
    HMODULE mod = ::LoadLibraryExW(L"amfrt64.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!mod) return false;
    ::FreeLibrary(mod);
    return true;
  }
  if (backend == EncoderBackend::NvencSdk) {
    HMODULE mod = ::LoadLibraryExW(L"nvEncodeAPI64.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!mod) mod = ::LoadLibraryW(L"nvEncodeAPI64.dll");
    if (!mod) return false;
    ::FreeLibrary(mod);
    return true;
  }
  if (IsFfmpegBackend(backend)) {
    return FfmpegEncoder::Available();
  }
  return false;
}
}  // namespace

// MARK: - GPU BGRA to NV12

bool GpuNv12::Init(ID3D11Device* device, int width, int height, uint8_t color) {
  device_ = device;
  color_ = color;
  width_ = width;
  height_ = height;
  device_->GetImmediateContext(&context_);
  if (FAILED(device_.As(&video_)) || FAILED(context_.As(&video_context_))) return false;
  for (auto& texture : ring_) {
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = width;
    desc.Height = height;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = color == 1 ? DXGI_FORMAT_AYUV : color == 2 ? DXGI_FORMAT_P010 : DXGI_FORMAT_NV12;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_VIDEO_ENCODER;
    if (FAILED(device_->CreateTexture2D(&desc, nullptr, &texture))) {
      desc.BindFlags = D3D11_BIND_RENDER_TARGET;
      if (FAILED(device_->CreateTexture2D(&desc, nullptr, &texture))) return false;
    }
  }
  return true;
}

ID3D11Texture2D* GpuNv12::Convert(ID3D11Texture2D* bgra, int width, int height, const Overlay& overlay) {
  if (!Prepare(bgra, width, height)) return nullptr;
  context_->CopySubresourceRegion(input_.Get(), 0, 0, 0, 0, bgra, 0, nullptr);
  if (overlay && !overlay(input_.Get(), context_.Get())) return nullptr;
  return Blit(input_view_.Get());
}

ID3D11Texture2D* GpuNv12::ConvertRetained(ID3D11Texture2D* bgra, int width, int height) {
  if (!Prepare(bgra, width, height)) return nullptr;
  if (retained_.Get() != bgra) {
    retained_ = bgra;
    retained_view_.Reset();
    D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC desc{};
    desc.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
    video_->CreateVideoProcessorInputView(bgra, enumerator_.Get(), &desc, &retained_view_);
  }
  if (retained_view_) {
    if (auto* result = Blit(retained_view_.Get())) return result;
    retained_view_.Reset();
  }
  return Convert(bgra, width, height);
}

ID3D11Texture2D* GpuNv12::Blit(ID3D11VideoProcessorInputView* input) {
  next_ = (next_ + 1) % kRing;
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.pInputSurface = input;
  if (FAILED(video_context_->VideoProcessorBlt(processor_.Get(), output_views_[next_].Get(), 0, 1, &stream))) {
    return nullptr;
  }
  return ring_[next_].Get();
}

bool GpuNv12::Prepare(ID3D11Texture2D* bgra, int width, int height) {
  D3D11_TEXTURE2D_DESC source{};
  bgra->GetDesc(&source);
  if (processor_ && source.Width == source_.Width && source.Height == source_.Height &&
      source.Format == source_.Format && width == content_w_ && height == content_h_) {
    return true;
  }
  processor_.Reset();
  input_.Reset();
  input_view_.Reset();
  retained_.Reset();
  retained_view_.Reset();
  for (auto& view : output_views_) view.Reset();
  source_ = source;
  content_w_ = width;
  content_h_ = height;
  D3D11_TEXTURE2D_DESC desc = source;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  desc.CPUAccessFlags = 0;
  desc.MiscFlags = 0;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  if (FAILED(device_->CreateTexture2D(&desc, nullptr, &input_))) return false;
  D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
  content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  content.InputWidth = source.Width;
  content.InputHeight = source.Height;
  content.OutputWidth = width_;
  content.OutputHeight = height_;
  content.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
  if (FAILED(video_->CreateVideoProcessorEnumerator(&content, &enumerator_)) ||
      FAILED(video_->CreateVideoProcessor(enumerator_.Get(), 0, &processor_))) {
    processor_.Reset();
    return false;
  }
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC in{};
  in.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  if (FAILED(video_->CreateVideoProcessorInputView(input_.Get(), enumerator_.Get(), &in, &input_view_))) {
    processor_.Reset();
    return false;
  }
  for (int i = 0; i < kRing; ++i) {
    D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC out{};
    out.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
    if (FAILED(video_->CreateVideoProcessorOutputView(ring_[i].Get(), enumerator_.Get(), &out, &output_views_[i]))) {
      processor_.Reset();
      return false;
    }
  }
  // Full-range RGB in, BT.709 limited-range YUV out (what the CPU path
  // and the viewers assume).
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE rgb{};
  rgb.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
  D3D11_VIDEO_PROCESSOR_COLOR_SPACE yuv{};
  yuv.YCbCr_Matrix = 1;
  yuv.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
  video_context_->VideoProcessorSetStreamColorSpace(processor_.Get(), 0, &rgb);
  video_context_->VideoProcessorSetOutputColorSpace(processor_.Get(), &yuv);
  if (color_) {
    ComPtr<ID3D11VideoProcessorEnumerator1> formats;
    ComPtr<ID3D11VideoContext1> color_context;
    BOOL supported = FALSE;
    const auto in_space = color_ == 2 ? DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709 : DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
    const auto out = color_ == 2 ? DXGI_COLOR_SPACE_YCBCR_STUDIO_G2084_LEFT_P2020 :
                                   DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709;
    const auto format = color_ == 2 ? DXGI_FORMAT_P010 : DXGI_FORMAT_AYUV;
    if (FAILED(enumerator_.As(&formats)) || FAILED(video_context_.As(&color_context)) ||
        FAILED(formats->CheckVideoProcessorFormatConversion(source.Format, in_space, format, out, &supported)) || !supported) {
      processor_.Reset();
      return false;
    }
    color_context->VideoProcessorSetStreamColorSpace1(processor_.Get(), 0, in_space);
    color_context->VideoProcessorSetOutputColorSpace1(processor_.Get(), out);
  }
  const RECT from{0, 0, width, height};
  const RECT to{0, 0, width_, height_};
  video_context_->VideoProcessorSetStreamSourceRect(processor_.Get(), 0, TRUE, &from);
  video_context_->VideoProcessorSetStreamDestRect(processor_.Get(), 0, TRUE, &to);
  video_context_->VideoProcessorSetOutputTargetRect(processor_.Get(), TRUE, &to);
  video_context_->VideoProcessorSetStreamFrameFormat(processor_.Get(), 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  video_context_->VideoProcessorSetStreamAutoProcessingMode(processor_.Get(), 0, FALSE);
  return true;
}

// MARK: - Video encoder

VideoEncoder::VideoEncoder(int width, int height, int fps, int bitrate, bool hardware, Send send, ID3D11Device* device,
                           bool hevc, bool av1, uint8_t color, FILE* log)
    : width_(width), height_(height), fps_(fps), hevc_(hevc), av1_(av1), color_(color), encoder_log_(log), send_(std::move(send)) {
  if (!hevc && !av1 && !color) h264_experiment_ = RequestedH264Backend();
  exp_flags_ = ReadRuntimeEncoderFlags();
  gpu_info_ = QueryGpuAdapterInfo(device);
  hardware_device_ = device;
  bitrate_ = bitrate;
  backend_chain_ = PlanEncoderBackends(GpuVendorFromId(gpu_info_.vendor_id), hevc_, av1_, color_,
                                       hardware, device != nullptr, exp_flags_);
  fallback_history_.Reset(backend_chain_.empty() ? EncoderBackend::Unknown : backend_chain_.front());
  OpenFromChain(0, bitrate, device);
}

void VideoEncoder::InheritFallbackHistory(const FallbackHistory& prior, EncoderBackend failed_backend,
                                          std::string_view reason) {
  fallback_history_ = prior;
  if (failed_backend != EncoderBackend::Unknown && !reason.empty()) {
    fallback_history_.RecordFailure(failed_backend, reason);
  }
  fallback_history_.RecordActive(active_backend_);
}

void VideoEncoder::LogEncoderEvent(const char* event, const char* detail) const {
  if (!encoder_log_) return;
  SYSTEMTIME st{};
  ::GetLocalTime(&st);
  std::fprintf(encoder_log_, "%02u:%02u:%02u.%03u [encoder] %s backend=%s name=%s fallback=%d reason=%s gpu=%s drv=%s%s%s\n",
               st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, event,
               EncoderBackendName(active_backend_), name_.c_str(), fallback_history_.fell_back() ? 1 : 0,
               fallback_history_.summary().c_str(), gpu_info_.name.c_str(), gpu_info_.driver_version.c_str(),
               detail && detail[0] ? " detail=" : "", detail && detail[0] ? detail : "");
  std::fflush(encoder_log_);
}

void VideoEncoder::CloseDirect() {
  direct_.reset();
  if (direct_worker_) {
    direct_worker_->Stop(std::chrono::milliseconds(500));
    direct_worker_.reset();
  }
}

bool VideoEncoder::OpenFromChain(size_t start_index, int bitrate, ID3D11Device* device) {
  for (size_t i = start_index; i < backend_chain_.size(); ++i) {
    const EncoderBackend candidate = backend_chain_[i];
    std::string fail_reason;
    if (OpenBackend(candidate, bitrate, device, &fail_reason)) {
      chain_index_ = i;
      active_backend_ = candidate;
      fallback_history_.RecordActive(candidate);
      health_guard_.ResetForBackend();
      {
        std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
        bitrate_monitor_.Reset(bitrate, BitrateComplianceMonitor::Clock::now());
      }
      mft_reopen_for_bitrate_.store(false, std::memory_order_relaxed);
      LogEncoderEvent("active");
      return true;
    }
    fallback_history_.RecordFailure(candidate, fail_reason.empty() ? "open_failed" : fail_reason);
    LogEncoderEvent("open_failed", (std::string(EncoderBackendName(candidate)) + ":" +
                                    (fail_reason.empty() ? "open_failed" : fail_reason)).c_str());
  }
  ok_ = false;
  return false;
}

bool VideoEncoder::OpenBackend(EncoderBackend backend, int bitrate, ID3D11Device* device, std::string* fail_reason) {
  if (IsDirectBackend(backend)) {
    return OpenDirectBackend(backend, bitrate, device, fail_reason);
  }
  if (backend == EncoderBackend::Mft) {
    if (OpenHardware(bitrate, device)) {
      active_backend_ = EncoderBackend::Mft;
      return true;
    }
    if (fail_reason) *fail_reason = "mft_open_failed";
    return false;
  }
  if (backend == EncoderBackend::Software) {
    if (OpenSoftware(bitrate)) {
      active_backend_ = EncoderBackend::Software;
      return true;
    }
    if (fail_reason) *fail_reason = "sw_open_failed";
    return false;
  }
  if (fail_reason) *fail_reason = "unknown_backend";
  return false;
}

bool VideoEncoder::OpenDirectBackend(EncoderBackend backend, int bitrate, ID3D11Device* device,
                                     std::string* fail_reason) {
  if (!device) {
    if (fail_reason) *fail_reason = "no_d3d_device";
    return false;
  }
  Reset();
  auto worker = std::make_unique<WatchdogWorker>();
  ComPtr<ID3D11Device> held_device = device;
  struct OpenResult {
    std::shared_ptr<DirectEncoder> encoder;
    std::string label;
    std::string reason;
  };
  auto result = std::make_shared<OpenResult>();
  const char* codec = hevc_ ? "H.265 Main" : "H.264 High";
  const int w = width_;
  const int h = height_;
  const int fps = fps_;
  const bool hevc = hevc_;
  FILE* log = encoder_log_;

  const auto st = worker->Run([backend, held_device, w, h, fps, bitrate, hevc, log, codec, result]() -> bool {
    if (backend == EncoderBackend::NvencSdk) {
      auto enc = NvencEncoder::Open(held_device.Get(), w, h, fps, bitrate, hevc, log);
      if (!enc) {
        result->reason = "open_failed";
        return false;
      }
      result->encoder = std::shared_ptr<DirectEncoder>(std::move(enc));
      result->label = std::string(codec) + " \xC2\xB7 NVIDIA NVENC";
      return true;
    }
    if (backend == EncoderBackend::Amf) {
      auto enc = AmdAmfEncoder::Open(held_device.Get(), w, h, fps, bitrate, hevc, log);
      if (!enc) {
        result->reason = "open_failed";
        return false;
      }
      result->encoder = std::shared_ptr<DirectEncoder>(std::move(enc));
      result->label = std::string(codec) + " \xC2\xB7 AMD AMF";
      return true;
    }
    if (IsFfmpegBackend(backend)) {
      std::string ff_reason;
      auto enc = FfmpegEncoder::Open(held_device.Get(), w, h, fps, bitrate, hevc, &ff_reason);
      if (!enc) {
        result->reason = ff_reason.empty() ? "open_failed" : ff_reason;
        return false;
      }
      result->label = std::string(codec) + " \xC2\xB7 " + enc->name();
      result->encoder = std::shared_ptr<DirectEncoder>(std::move(enc));
      return true;
    }
    result->reason = "unsupported";
    return false;
  }, kDirectOpenWatchdog);

  if (st != WatchdogWorker::Status::Ok || !result->encoder) {
    if (fail_reason) {
      if (st == WatchdogWorker::Status::Timeout) *fail_reason = "open_timeout";
      else *fail_reason = result->reason.empty() ? "open_failed" : result->reason;
    }
    if (!hevc_) LogH264Experiment("open_failed backend=%s reason=%s", EncoderBackendName(backend),
                                  fail_reason ? fail_reason->c_str() : "");
    return false;
  }

  worker->HoldOwner(result->encoder);
  direct_ = std::move(result->encoder);
  direct_worker_ = std::move(worker);
  name_ = std::move(result->label);
  active_backend_ = backend;
  hardware_device_ = device;
  direct_keyframe_ = true;
  high_ = !hevc_;
  bitrate_ = bitrate;
  ok_ = true;
  if (!hevc_) LogH264Experiment("active name=%s backend=%s", name_.c_str(), EncoderBackendName(backend));
  return true;
}

bool VideoEncoder::ReopenCurrentBackend(int bitrate, const char* reason) {
  LogEncoderEvent("reopen", reason);
  std::string err;
  const EncoderBackend current = active_backend_;
  if (OpenBackend(current, bitrate, hardware_device_.Get(), &err)) {
    active_backend_ = current;
    fallback_history_.RecordActive(current);
    RequestKeyframe();
    {
      std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
      bitrate_monitor_.OnReopened(bitrate, BitrateComplianceMonitor::Clock::now());
    }
    mft_reopen_for_bitrate_.store(false, std::memory_order_relaxed);
    return true;
  }
  fallback_history_.RecordFailure(current, std::string(reason) + "_" + (err.empty() ? "reopen_failed" : err));
  if (OpenFromChain(chain_index_ + 1, bitrate, hardware_device_.Get())) {
    RequestKeyframe();
    return true;
  }
  return false;
}

bool VideoEncoder::OpenSoftware(int bitrate) {
  Reset();
  ok_ = false;
  if (hevc_ || av1_) {
    if (error_.empty()) error_ = av1_ ? "No GPU AV1 encoder" : "No GPU H.265 encoder";
    return false;
  }
  HRESULT hr = ::CoCreateInstance(CLSID_CMSH264EncoderMFT, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&encoder_));
  if (FAILED(hr)) {
    error_ = Failure("Windows H.264 encoder", hr);
    return false;
  }
  ok_ = Setup(bitrate);
  name_ = std::string(high_ ? "H.264 High" : "H.264") + " \xC2\xB7 CPU";
  if (h264_experiment_ != H264Backend::Default) {
    name_ += " MFT";
    LogH264Experiment("active name=%s ok=%d", name_.c_str(), ok_);
  }
  return ok_;
}

VideoEncoder::~VideoEncoder() { Reset(); }

std::string VideoEncoder::error() {
  std::lock_guard<std::mutex> lock(mutex_);
  return error_;
}

// The producer checks readiness before selecting the most recent desktop frame.
void VideoEncoder::WaitForGpuInput(std::chrono::microseconds timeout) {
  if (direct_) return;
  std::unique_lock<std::mutex> lock(mutex_);
  wake_.wait_for(lock, timeout, [this] { return failed_ || need_input_ > 0; });
}

// Lets an async MFT finish its in-flight GPU encode before DXGI calls
// AcquireNextFrame(wait_ms) on the shared D3D11 device (which can hold the
// D3D11 multithread lock for the whole timeout and stall MFT output by 10-40 ms).
void VideoEncoder::WaitForAsyncOutput(std::chrono::microseconds timeout) {
  if (direct_ || !async_ || timeout <= std::chrono::microseconds::zero()) return;
  std::unique_lock<std::mutex> lock(mutex_);
  if (failed_ || in_flight_ <= 0 || !async_wait_guard_.ShouldWait()) return;
  const bool drained = wake_.wait_for(lock, timeout, [this] { return failed_ || in_flight_ <= 0; });
  if (!failed_) async_wait_guard_.RecordResult(drained);
}

bool VideoEncoder::EncodeTextureDirect(ID3D11Texture2D* texture, int64_t source_us, int depth) {
  if (!direct_ || !direct_worker_) return false;
  const int64_t pts = frame_ * 10000000 / fps_;
  const int64_t duration = (++frame_) * 10000000 / fps_ - pts;
  const auto submitted = std::chrono::steady_clock::now();
  const bool force = std::exchange(direct_keyframe_, false);
  struct EncodeJob {
    ComPtr<ID3D11Texture2D> texture;
    std::vector<uint8_t> output;
  };
  auto job = std::make_shared<EncodeJob>();
  job->texture = texture;
  auto enc = direct_;

  const auto status = direct_worker_->Run([enc, job, pts, duration, force]() -> bool {
    bool got = false;
    const bool ok = enc->Encode(job->texture.Get(), pts, duration, force, [&](const uint8_t* data, size_t length) {
      if (data && length > 0) {
        job->output.assign(data, data + length);
        got = true;
      }
    });
    return ok && got;
  }, kDirectEncodeWatchdog);

  const auto now = std::chrono::steady_clock::now();
  if (status == WatchdogWorker::Status::Ok && !job->output.empty()) {
    NoteEncoded(submitted);
    const uint8_t* frame = nullptr;
    size_t size = 0;
    if (Normalize(job->output.data(), job->output.size(), &frame, &size) && size) {
      bool is_key = false;
      if (hevc_) {
        is_key = HasRandomAccessPicture(frame, size, true);
      } else {
        const unsigned nal = H264NalFlags(frame, size);
        is_key = (nal & 1) != 0;
        if (nal & 2) {
          TagH264Bt709(frame, size, h264_tagged_);
          if (!h264_tagged_.empty()) {
            frame = h264_tagged_.data();
            size = h264_tagged_.size();
          }
        }
        if (force && nal != 7) {
          // Forced keyframe lacked SPS/PPS/IDR; fall through to recovery.
          goto recover;
        }
      }
      health_guard_.RecordSuccess(now);
      SendPicture(frame, size, source_us, pts, true, false, send_, true);

      BitrateAction rate_action = BitrateAction::None;
      {
        std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
        rate_action = bitrate_monitor_.OnEncodedFrame(size, is_key, now);
      }
      if (rate_action == BitrateAction::ReopenWithIdr) {
        ReopenCurrentBackend(bitrate_, "bitrate_mismatch");
      }
      return true;
    }
  }

recover:
  const bool timed_out = (status == WatchdogWorker::Status::Timeout || status == WatchdogWorker::Status::Abandoned);
  const char* reason = timed_out ? "watchdog_timeout" : "encode_failed";
  const EncoderBackend failed_backend = active_backend_;
  const auto device = hardware_device_;
  LogEncoderEvent(reason, EncoderBackendName(failed_backend));
  if (!hevc_) {
    LogH264Experiment("encode_failed name=%s backend=%s reason=%s pts=%lld",
                      name_.c_str(), EncoderBackendName(failed_backend), reason, static_cast<long long>(pts));
  }
  CloseDirect();

  const HealthAction action = health_guard_.RecordFailure(timed_out, now);
  if (action == HealthAction::RebuildSame) {
    LogEncoderEvent("watchdog_rebuild", EncoderBackendName(failed_backend));
    std::string rebuild_err;
    if (OpenBackend(failed_backend, bitrate_, device.Get(), &rebuild_err)) {
      active_backend_ = failed_backend;
      direct_keyframe_ = true;
      if (depth < 2) return EncodeTextureDirect(texture, source_us, depth + 1);
      return true;
    }
  }

  fallback_history_.RecordFailure(failed_backend, reason);
  if (OpenFromChain(chain_index_ + 1, bitrate_, device.Get())) {
    if (direct_) {
      direct_keyframe_ = true;
      if (depth < 2) return EncodeTextureDirect(texture, source_us, depth + 1);
      return true;
    }
    if (gpu_input()) {
      RequestKeyframe();
      if (depth < 2) return EncodeTexture(texture, source_us);
      return true;
    }
  }
  // Capture restarts on the memory path if the fallback cannot ingest this texture.
  return false;
}

bool VideoEncoder::EncodeTexture(ID3D11Texture2D* texture, int64_t source_us) {
  if (direct_) return EncodeTextureDirect(texture, source_us, 0);
  if (mft_reopen_for_bitrate_.exchange(false, std::memory_order_relaxed)) {
    if (!ReopenCurrentBackend(bitrate_, "bitrate_mismatch") || !gpu_input()) return false;
  }
  ComPtr<IMFSample> sample;
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(::MFCreateSample(&sample)) ||
      FAILED(::MFCreateDXGISurfaceBuffer(__uuidof(ID3D11Texture2D), texture, 0, FALSE, &buffer))) {
    return true;
  }
  ComPtr<IMF2DBuffer> plane;
  DWORD length = 0;
  if (SUCCEEDED(buffer.As(&plane)) && SUCCEEDED(plane->GetContiguousLength(&length))) buffer->SetCurrentLength(length);
  sample->AddBuffer(buffer.Get());
  const int64_t time = frame_ * 10000000 / fps_;
  sample->SetSampleTime(time);
  sample->SetSampleDuration((++frame_) * 10000000 / fps_ - time);
  RememberTiming(time, source_us);
  return EncodeAsync(sample.Get());
}

void VideoEncoder::BeginDisplaySwitch(std::function<void()> ready) {
  std::lock_guard<std::mutex> lock(display_mutex_);
  first_display_time_ = frame_ * 10000000 / fps_;
  display_ready_ = std::move(ready);
}

bool VideoEncoder::DisplaySwitchPending() {
  std::lock_guard<std::mutex> lock(display_mutex_);
  return static_cast<bool>(display_ready_);
}

void VideoEncoder::RequestKeyframe() {
  if (direct_) direct_keyframe_ = true;
  else {
    const bool accepted = SetOption(CODECAPI_AVEncVideoForceKeyFrame, 1);
    if (h264_experiment_ != H264Backend::Default) {
      LogH264Experiment("keyframe backend=mft accepted=%d", accepted);
    }
  }
}

bool VideoEncoder::InvalidateRefFrames(uint64_t timestamp) {
  if (!direct_ || !direct_worker_) return false;
  auto enc = direct_;
  return direct_worker_->Run([enc, timestamp] { return enc->InvalidateRefFrames(timestamp); },
                             kDirectControlWatchdog) == WatchdogWorker::Status::Ok;
}

bool VideoEncoder::SetBitrate(int bitrate) {
  if (bitrate < kMinVideoBitrate || bitrate > kMaxVideoBitrate) return false;
  const auto now = BitrateComplianceMonitor::Clock::now();
  if (direct_ && direct_worker_) {
    auto enc = direct_;
    const auto st = direct_worker_->Run([enc, bitrate] { return enc->SetBitrate(bitrate); }, kDirectControlWatchdog);
    if (st == WatchdogWorker::Status::Timeout || st == WatchdogWorker::Status::Abandoned) {
      const EncoderBackend failed = active_backend_;
      LogEncoderEvent("watchdog_timeout_bitrate", EncoderBackendName(failed));
      CloseDirect();
      fallback_history_.RecordFailure(failed, "watchdog_timeout");
      if (OpenFromChain(chain_index_ + 1, bitrate, hardware_device_.Get())) {
        bitrate_ = bitrate;
        RequestKeyframe();
        return gpu_input();
      }
      return false;
    }
    const bool driver_ok = (st == WatchdogWorker::Status::Ok);
    BitrateAction action = BitrateAction::None;
    {
      std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
      action = bitrate_monitor_.OnBitrateRequested(bitrate, driver_ok, now);
    }
    if (action == BitrateAction::ReopenWithIdr) {
      if (ReopenCurrentBackend(bitrate, "bitrate_rejected")) {
        bitrate_ = bitrate;
        return gpu_input();
      }
      return false;
    }
    if (!driver_ok) return false;
    bitrate_ = bitrate;
    return true;
  }
  const bool applied = ApplyBitrate(bitrate);
  if (h264_experiment_ != H264Backend::Default) {
    LogMftRate(bitrate, applied);
  }
  if (recover_amd_hevc_skip_ || trace_amd_hevc_) amd_hevc_target_.store(bitrate_, std::memory_order_relaxed);
  if (async_) {
    BitrateAction action = BitrateAction::None;
    {
      std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
      action = bitrate_monitor_.OnBitrateRequested(bitrate, applied, now);
    }
    if (action == BitrateAction::ReopenWithIdr) {
      if (ReopenCurrentBackend(bitrate, "bitrate_rejected")) {
        bitrate_ = bitrate;
        return true;
      }
    }
  }
  return applied;
}

bool VideoEncoder::ApplyBitrate(int bitrate) {
  auto write = [this](const GUID& option, int& applied, int value) {
    if (applied != value && !SetOption(option, value)) return false;
    const int64_t actual = h264_experiment_ != H264Backend::Default ? ReadOption(option) : -1;
    if (actual >= 0 && actual <= kMaxVideoBitrate) {
      applied = static_cast<int>(actual);
      return applied == value;
    }
    applied = value;
    return true;
  };
  if (!peak_bitrate_) return write(CODECAPI_AVEncCommonMeanBitRate, bitrate_, bitrate);

  // Raise the peak before the mean, lower the mean before the peak. Retain
  // driver-acknowledged values even if rolling back a partial change fails.
  const bool raise_peak = bitrate > peak_bitrate_;
  const GUID& first = raise_peak ? CODECAPI_AVEncCommonMaxBitRate : CODECAPI_AVEncCommonMeanBitRate;
  const GUID& second = raise_peak ? CODECAPI_AVEncCommonMeanBitRate : CODECAPI_AVEncCommonMaxBitRate;
  int& first_value = raise_peak ? peak_bitrate_ : bitrate_;
  int& second_value = raise_peak ? bitrate_ : peak_bitrate_;
  const int previous = first_value;
  if (!write(first, first_value, bitrate)) return false;
  if (write(second, second_value, bitrate)) return true;
  write(first, first_value, previous);
  return false;
}

bool VideoEncoder::Encode(const std::vector<uint8_t>& nv12, int64_t source_us) {
  if (async_ && mft_reopen_for_bitrate_.exchange(false, std::memory_order_relaxed)) {
    if (!ReopenCurrentBackend(bitrate_, "bitrate_mismatch")) return false;
  }
  const Send& send = send_;
  ComPtr<IMFSample> sample;
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(::MFCreateSample(&sample)) ||
      FAILED(::MFCreateMemoryBuffer(static_cast<DWORD>(nv12.size()), &buffer))) {
    return true;
  }
  BYTE* dst = nullptr;
  if (FAILED(buffer->Lock(&dst, nullptr, nullptr))) return true;
  std::memcpy(dst, nv12.data(), nv12.size());
  buffer->Unlock();
  buffer->SetCurrentLength(static_cast<DWORD>(nv12.size()));
  sample->AddBuffer(buffer.Get());
  const int64_t time = frame_ * 10000000 / fps_;
  sample->SetSampleTime(time);
  sample->SetSampleDuration((++frame_) * 10000000 / fps_ - time);
  RememberTiming(time, source_us);
  if (async_) return EncodeAsync(sample.Get());
  const auto submitted = std::chrono::steady_clock::now();
  struct Timed {
    VideoEncoder* self;
    std::chrono::steady_clock::time_point at;
    ~Timed() { self->NoteEncoded(at); }
  } timed{this, submitted};
  HRESULT status = encoder_->ProcessInput(0, sample.Get(), 0);
  if (status == MF_E_NOTACCEPTING) {
    if (!Drain(send)) return false;
    status = encoder_->ProcessInput(0, sample.Get(), 0);
  }
  if (FAILED(status)) {
    error_ = Failure("H.264 encode", status);
    return false;
  }
  return Drain(send);
}

double VideoEncoder::TakeEncodeAverage() {
  std::lock_guard<std::mutex> lock(stats_mutex_);
  const double average = encode_count_ ? encode_total_ / encode_count_ : 0;
  encode_total_ = 0;
  encode_count_ = 0;
  return average;
}

void VideoEncoder::Reset() {
  CloseDirect();
  if (encoder_) {
    encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
    if (async_) encoder_->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH, 0);
    // Ends the output thread's wait for events.
    ComPtr<IMFShutdown> shutdown;
    if (SUCCEEDED(encoder_.As(&shutdown))) shutdown->Shutdown();
  }
  if (activate_) activate_->ShutdownObject();
  if (output_thread_.joinable()) output_thread_.join();
  LogAmdHevcOutput();
  amd_hevc_stats_ = {};
  skip_recovery_ = {};
  failed_ = false;
  events_.Reset();
  codec_.Reset();
  encoder_.Reset();
  manager_.Reset();
  activate_.Reset();
  async_ = false;
  high_ = false;
  need_input_ = 0;
  in_flight_ = 0;
  async_wait_guard_.Reset();
  if (h264_experiment_ != H264Backend::Default) {
    timing_by_pts_.clear();
    h264_headers_.clear();
  }
}

bool VideoEncoder::OpenHardware(int bitrate, ID3D11Device* device) {
  MFT_REGISTER_TYPE_INFO output{MFMediaType_Video, av1_ ? MFVideoFormat_AV1 : hevc_ ? MFVideoFormat_HEVC : MFVideoFormat_H264};
  IMFActivate** list = nullptr;
  UINT32 count = 0;
  if (FAILED(::MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER, nullptr,
                         &output, &list, &count))) {
    return false;
  }
  bool opened = false;
  for (UINT32 i = 0; i < count; ++i) {
    if (!opened) {
      Reset();
      activate_ = list[i];
      if (SUCCEEDED(activate_->ActivateObject(IID_PPV_ARGS(&encoder_)))) {
        wchar_t* friendly = nullptr;
        UINT32 length = 0;
        std::string vendor = "GPU";
        if (SUCCEEDED(activate_->GetAllocatedString(MFT_FRIENDLY_NAME_Attribute, &friendly, &length))) {
          const std::wstring text(friendly, length);
          ::CoTaskMemFree(friendly);
          if (text.find(L"AMD") != std::wstring::npos) vendor = "AMD";
          else if (text.find(L"NVIDIA") != std::wstring::npos) vendor = "NVIDIA";
          else if (text.find(L"Intel") != std::wstring::npos) vendor = "Intel";
        }
        ComPtr<IMFAttributes> attributes;
        if (SUCCEEDED(encoder_->GetAttributes(&attributes))) {
          attributes->SetUINT32(MF_TRANSFORM_ASYNC_UNLOCK, TRUE);
          attributes->SetUINT32(MF_LOW_LATENCY, TRUE);
        }
        async_ = true;
        if (device && attributes && MFGetAttributeUINT32(attributes.Get(), MF_SA_D3D11_AWARE, FALSE)) {
          UINT token = 0;
          if (SUCCEEDED(::MFCreateDXGIDeviceManager(&token, &manager_)) &&
              (FAILED(manager_->ResetDevice(device, token)) ||
               FAILED(encoder_->ProcessMessage(MFT_MESSAGE_SET_D3D_MANAGER,
                                               reinterpret_cast<ULONG_PTR>(manager_.Get()))))) {
            manager_.Reset();
          }
        }
        if ((!color_ || manager_) && SUCCEEDED(encoder_.As(&events_)) && Setup(bitrate, vendor == "AMD")) {
          const char* codec = color_ == 1 ? "H.265 4:4:4" : color_ == 2 ? "H.265 Main 10" :
                              av1_ ? "AV1 Main" : hevc_ ? "H.265 Main" : high_ ? "H.264 High" : "H.264";
          name_ = std::string(codec) + " \xC2\xB7 " + vendor;
          if (h264_experiment_ != H264Backend::Default) {
            name_ += " MFT";
            LogH264Experiment("active name=%s gpu=%d", name_.c_str(), manager_ != nullptr);
          }
          opened = true;
          output_thread_ = std::thread([this] { Outputs(); });
        }
      }
      if (!opened) Reset();
    }
    list[i]->Release();
  }
  ::CoTaskMemFree(list);
  ok_ = opened;
  return opened;
}

bool VideoEncoder::Setup(int bitrate, bool amd) {
  const bool amd_hevc_sdr = amd && hevc_ && !av1_ && !color_;
  strip_amd_hevc_filler_ = amd_hevc_sdr && EncoderExperimentEnabled(L"OPENREMOTE_AMD_HEVC_STRIP_FILLER");
  recover_amd_hevc_skip_ = amd_hevc_sdr && EncoderExperimentEnabled(L"OPENREMOTE_AMD_HEVC_RECOVER_SKIP");
  trace_amd_hevc_ = amd_hevc_sdr && EncoderExperimentEnabled(L"OPENREMOTE_AMD_HEVC_TRACE");
  amd_hevc_target_.store(bitrate, std::memory_order_relaxed);
  encoder_->QueryInterface(IID_ICodecAPI, reinterpret_cast<void**>(codec_.ReleaseAndGetAddressOf()));
  SetOption(CODECAPI_AVEncCommonRateControlMode, eAVEncCommonRateControlMode_CBR);
  SetOption(CODECAPI_AVEncCommonMeanBitRate, bitrate);
  // Some AMD HEVC transforms acknowledge a new mean but keep emitting at the
  // old cap until explicitly given a peak. Unsupported transforms stay on the
  // existing mean-only path.
  peak_bitrate_ = amd && (hevc_ || h264_experiment_ != H264Backend::Default) && SetOption(CODECAPI_AVEncCommonMaxBitRate, bitrate) ? bitrate : 0;
  // Lost frames are repaired on request (PLI); periodic keyframes would
  // only add bursts.
  SetOption(CODECAPI_AVEncMPVGOPSize, fps_ * 60);
  SetOption(CODECAPI_AVEncMPVDefaultBPictureCount, 0);
  if (h264_experiment_ != H264Backend::Default) {
    SetOption(CODECAPI_AVEncCommonQualityVsSpeed, 0);  // 0 is the fastest CodecAPI setting.
    SetOption(CODECAPI_AVEncVideoMaxNumRefFrame, 1);
  }
  if (codec_) {
    VARIANT on{};
    on.vt = VT_BOOL;
    on.boolVal = VARIANT_TRUE;
    codec_->SetValue(&CODECAPI_AVLowLatencyMode, &on);
  }
  bitrate_ = bitrate;
  HRESULT hr;
  ComPtr<IMFMediaType> output, input;
  ::MFCreateMediaType(&output);
  Common(output.Get(), av1_ ? MFVideoFormat_AV1 : hevc_ ? MFVideoFormat_HEVC : MFVideoFormat_H264);
  output->SetUINT32(MF_MT_AVG_BITRATE, static_cast<UINT32>(bitrate));
  auto set_color = [this](IMFMediaType* type) {
    if (!color_) return;
    type->SetUINT32(MF_MT_VIDEO_PRIMARIES, color_ == 2 ? MFVideoPrimaries_BT2020 : MFVideoPrimaries_BT709);
    type->SetUINT32(MF_MT_TRANSFER_FUNCTION, color_ == 2 ? MFVideoTransFunc_2084 : MFVideoTransFunc_709);
    type->SetUINT32(MF_MT_YUV_MATRIX, color_ == 2 ? MFVideoTransferMatrix_BT2020_10 : MFVideoTransferMatrix_BT709);
    type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
  };
  set_color(output.Get());
  if (av1_) {
    output->SetUINT32(MF_MT_MPEG2_PROFILE, 0);  // AV1 Main, NV12 input.
    if (FAILED(hr = encoder_->SetOutputType(0, output.Get(), 0))) {
      error_ = Failure("AV1 output type", hr);
      return false;
    }
  } else if (hevc_) {
    const auto profile = color_ == 1 ? eAVEncH265VProfile_Main_444_8 :
                         color_ == 2 ? eAVEncH265VProfile_Main_420_10 : eAVEncH265VProfile_Main_420_8;
    output->SetUINT32(MF_MT_MPEG2_PROFILE, profile);
    hr = encoder_->SetOutputType(0, output.Get(), 0);
    if (FAILED(hr)) {
      const int64_t pixels = int64_t(width_) * height_;
      auto level = pixels > 1920 * 1088 ? eAVEncH265VLevel5_1 : eAVEncH265VLevel4_1;
      int fallback_max_bitrate = kDefaultVideoBitrate;
      if (pixels >= 3840LL * 2160 && fps_ >= 120) {
        // HEVC Annex A luma samples/s and Main-tier bitrates. Level 5.1
        // covers UHD60; UHD120 needs 5.2, and larger/faster modes need 6.x.
        const int64_t samples_per_second = pixels * fps_;
        if (samples_per_second <= 1069547520LL) {
          level = eAVEncH265VLevel5_2;
          fallback_max_bitrate = 60000000;
        } else if (samples_per_second <= 2139095040LL) {
          level = eAVEncH265VLevel6_1;
          fallback_max_bitrate = 120000000;
        } else {
          level = eAVEncH265VLevel6_2;
          fallback_max_bitrate = 240000000;
        }
      }
      if (bitrate <= fallback_max_bitrate) {
        output->SetUINT32(MF_MT_MPEG2_LEVEL, level);
        hr = encoder_->SetOutputType(0, output.Get(), 0);
      }
    }
    if (FAILED(hr)) {
      error_ = Failure("H.265 output type", hr);
      return false;
    }
  } else {
    // High (CABAC, 8x8 transforms: sharper text for the bits); Baseline
    // where the encoder has no High.
    output->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_High);
    if (h264_experiment_ != H264Backend::Default)
      output->SetUINT32(MF_MT_MPEG2_LEVEL, H264Level(width_, height_, fps_, bitrate));
    hr = encoder_->SetOutputType(0, output.Get(), 0);
    if (FAILED(hr) && h264_experiment_ != H264Backend::Default) {
      output->DeleteItem(MF_MT_MPEG2_LEVEL);
      hr = encoder_->SetOutputType(0, output.Get(), 0);
    }
    if (FAILED(hr) && bitrate <= kDefaultVideoBitrate) {
      output->SetUINT32(MF_MT_MPEG2_LEVEL, width_ * height_ > 1920 * 1088 ? eAVEncH264VLevel5_2 : eAVEncH264VLevel4_2);
      hr = encoder_->SetOutputType(0, output.Get(), 0);
    }
    if (FAILED(hr)) {
      output->SetUINT32(MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Base);
      hr = encoder_->SetOutputType(0, output.Get(), 0);
    } else {
      high_ = true;
    }
    if (FAILED(hr)) {
      error_ = Failure("H.264 output type", hr);
      return false;
    }
  }
  ::MFCreateMediaType(&input);
  Common(input.Get(), color_ == 1 ? MFVideoFormat_AYUV : color_ == 2 ? MFVideoFormat_P010 : MFVideoFormat_NV12);
  set_color(input.Get());
  input->SetUINT32(MF_MT_DEFAULT_STRIDE, static_cast<UINT32>(width_ * (color_ == 1 ? 4 : color_ == 2 ? 2 : 1)));
  if (FAILED(hr = encoder_->SetInputType(0, input.Get(), 0))) {
    error_ = Failure("NV12 input type", hr);
    return false;
  }
  encoder_->GetOutputStreamInfo(0, &info_);
  if (FAILED(hr = encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)) ||
      FAILED(hr = encoder_->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0))) {
    error_ = Failure("Video encoder start", hr);
    return false;
  }
  if (h264_experiment_ != H264Backend::Default) {
    ComPtr<IMFMediaType> active;
    if (SUCCEEDED(encoder_->GetOutputCurrentType(0, &active))) {
      UINT32 bytes = 0;
      if (SUCCEEDED(active->GetBlobSize(MF_MT_MPEG_SEQUENCE_HEADER, &bytes)) && bytes <= 65536) {
        h264_headers_.resize(bytes);
        if (FAILED(active->GetBlob(MF_MT_MPEG_SEQUENCE_HEADER, h264_headers_.data(), bytes, nullptr)))
          h264_headers_.clear();
      }
      LogH264Experiment("mft_color matrix=%u transfer=%u primaries=%u range=%u profile=%u level=%u",
                       MFGetAttributeUINT32(active.Get(), MF_MT_YUV_MATRIX, 0),
                       MFGetAttributeUINT32(active.Get(), MF_MT_TRANSFER_FUNCTION, 0),
                       MFGetAttributeUINT32(active.Get(), MF_MT_VIDEO_PRIMARIES, 0),
                       MFGetAttributeUINT32(active.Get(), MF_MT_VIDEO_NOMINAL_RANGE, 0),
                       MFGetAttributeUINT32(active.Get(), MF_MT_MPEG2_PROFILE, 0),
                       MFGetAttributeUINT32(active.Get(), MF_MT_MPEG2_LEVEL, 0));
    }
    LogH264Experiment("mft_open rc=%lld speed=%lld latency=%lld b=%lld refs=%lld gop=%lld",
                      ReadOption(CODECAPI_AVEncCommonRateControlMode), ReadOption(CODECAPI_AVEncCommonQualityVsSpeed),
                      ReadOption(CODECAPI_AVLowLatencyMode), ReadOption(CODECAPI_AVEncMPVDefaultBPictureCount),
                      ReadOption(CODECAPI_AVEncVideoMaxNumRefFrame), ReadOption(CODECAPI_AVEncMPVGOPSize));
    LogMftRate(bitrate, true);
    RequestKeyframe();
  }
  return true;
}

void VideoEncoder::Outputs() {
  while (true) {
    ComPtr<IMFMediaEvent> event;
    HRESULT hr = events_->GetEvent(0, &event);
    MediaEventType type = MEUnknown;
    if (SUCCEEDED(hr)) event->GetType(&type);
    if (SUCCEEDED(hr) && type == MEError) event->GetStatus(&hr);
    if (FAILED(hr)) {
      std::lock_guard<std::mutex> lock(mutex_);
      if (!failed_) error_ = Failure("GPU video encoder", hr);
      failed_ = true;
      wake_.notify_all();
      return;
    }
    if (type == METransformNeedInput) {
      std::lock_guard<std::mutex> lock(mutex_);
      ++need_input_;
      wake_.notify_all();
    } else if (type == METransformHaveOutput && !OutputOne(send_)) {
      std::lock_guard<std::mutex> lock(mutex_);
      failed_ = true;
      wake_.notify_all();
      return;
    }
  }
}

bool VideoEncoder::EncodeAsync(IMFSample* sample) {
  {
    // Busy encoder (rare): drop this picture rather than queue it.
    std::unique_lock<std::mutex> lock(mutex_);
    if (!wake_.wait_for(lock, std::chrono::milliseconds(30), [this] { return failed_ || need_input_ > 0; })) return true;
    if (failed_) return false;
    --need_input_;
  }
  const auto submitted = std::chrono::steady_clock::now();
  const HRESULT status = encoder_->ProcessInput(0, sample, 0);
  if (FAILED(status)) {
    std::lock_guard<std::mutex> lock(mutex_);
    error_ = Failure("GPU video encode", status);
    return false;
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    ++in_flight_;
  }
  std::lock_guard<std::mutex> lock(stats_mutex_);
  if (submitted_.size() < 16) submitted_.push_back(submitted);
  return true;
}

void VideoEncoder::NoteEncoded(std::chrono::steady_clock::time_point submitted) {
  std::lock_guard<std::mutex> lock(stats_mutex_);
  encode_total_ += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - submitted).count();
  ++encode_count_;
}

void VideoEncoder::RememberTiming(int64_t pts, int64_t source_us) {
  if (source_us <= 0 || av1_ || color_) return;
  std::lock_guard<std::mutex> lock(timing_mutex_);
  timing_by_pts_[pts] = source_us;
  while (timing_by_pts_.size() > 64) timing_by_pts_.erase(timing_by_pts_.begin());
}

// Returns false if no output sample could be prepared for ProcessOutput.
bool VideoEncoder::TryProcessOutput(ComPtr<IMFSample>& owned, HRESULT& status) {
  MFT_OUTPUT_DATA_BUFFER result{};
  if (!(info_.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES)) {
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(::MFCreateMemoryBuffer((std::max)(info_.cbSize, static_cast<DWORD>(1u << 21)), &buffer)) ||
        FAILED(::MFCreateSample(&owned))) {
      return false;
    }
    owned->AddBuffer(buffer.Get());
    result.pSample = owned.Get();
  }
  DWORD flags = 0;
  status = encoder_->ProcessOutput(0, 1, &result, &flags);
  if (result.pEvents) result.pEvents->Release();
  if (result.pSample && result.pSample != owned.Get()) owned.Attach(result.pSample);
  return true;
}

bool VideoEncoder::OutputOne(const Send& send) {
  ComPtr<IMFSample> owned;
  HRESULT status;
  if (!TryProcessOutput(owned, status)) return true;
  if (status == MF_E_TRANSFORM_STREAM_CHANGE) {
    ComPtr<IMFMediaType> change;
    GUID subtype{};
    if (FAILED(encoder_->GetOutputAvailableType(0, 0, &change)) ||
        (av1_ && (FAILED(change->GetGUID(MF_MT_SUBTYPE, &subtype)) || subtype != MFVideoFormat_AV1)) ||
        FAILED(encoder_->SetOutputType(0, change.Get(), 0))) {
      error_ = "GPU video stream change";
      return false;
    }
    encoder_->GetOutputStreamInfo(0, &info_);
    return true;
  }
  if (status == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
  if (FAILED(status)) {
    error_ = Failure("GPU video output", status);
    return false;
  }
  if (owned) Publish(owned.Get(), send);
  return true;
}

void VideoEncoder::Publish(IMFSample* sample, const Send& send) {
  int64_t source_us = 0;
  LONGLONG pts = 0;
  const bool timed = SUCCEEDED(sample->GetSampleTime(&pts));
  if (timed) {
    std::lock_guard<std::mutex> lock(timing_mutex_);
    const auto found = timing_by_pts_.find(pts);
    if (found != timing_by_pts_.end()) {
      source_us = found->second;
      timing_by_pts_.erase(found);
    }
  }
  if (async_) {
    std::chrono::steady_clock::time_point submitted{};
    {
      std::lock_guard<std::mutex> lock(stats_mutex_);
      if (!submitted_.empty()) {
        submitted = submitted_.front();
        submitted_.pop_front();
      }
    }
    if (submitted.time_since_epoch().count()) NoteEncoded(submitted);
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (in_flight_ > 0) --in_flight_;
      wake_.notify_all();
    }
  }
  ComPtr<IMFMediaBuffer> buffer;
  if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return;
  BYTE* bytes = nullptr;
  DWORD count = 0;
  if (FAILED(buffer->Lock(&bytes, nullptr, &count))) return;
  const uint8_t* frame = nullptr;
  size_t size = 0;
  bool random_access = false;
  const bool normalized = av1_ ?
      NormalizeAv1(bytes, count, MFGetAttributeUINT32(sample, MFSampleExtension_CleanPoint, FALSE) != 0,
                   &frame, &size, &random_access) :
      Normalize(bytes, count, &frame, &size);
  const bool inspect = strip_amd_hevc_filler_ || recover_amd_hevc_skip_ || trace_amd_hevc_;
  HevcOutput hevc_output;
  const bool inspected = inspect && normalized && size > 0 &&
                         InspectHevcOutput(frame, size, hevc_output,
                                           strip_amd_hevc_filler_ ? &without_filler_ : nullptr);
  const size_t removed = strip_amd_hevc_filler_ && inspected ? hevc_output.filler_bytes : 0;
  bool queued = false;
  if (normalized && size > 0) {
    if (removed) {
      frame = without_filler_.data();
      size = without_filler_.size();
    }
    if (h264_experiment_ != H264Backend::Default) {
      auto nal = H264NalFlags(frame, size);
      if ((nal & 1) && nal != 7 && IsAnnexB(h264_headers_.data(), h264_headers_.size()) &&
          H264NalFlags(h264_headers_.data(), h264_headers_.size()) == 6) {
        h264_with_headers_ = h264_headers_;
        h264_with_headers_.insert(h264_with_headers_.end(), frame, frame + size);
        frame = h264_with_headers_.data();
        size = h264_with_headers_.size();
        nal = 7;
      }
      if (nal & 2) {
        TagH264Bt709(frame, size, h264_tagged_);
        if (!h264_tagged_.empty()) {
          frame = h264_tagged_.data();
          size = h264_tagged_.size();
        }
      }
    }
    if (size > 0) {
      queued = SendPicture(frame, size, source_us, pts, timed, random_access, send, false);
      if (async_ && queued) {
        const bool is_key = av1_ ? random_access
                                 : (hevc_ ? HasRandomAccessPicture(frame, size, true)
                                          : ((H264NalFlags(frame, size) & 1) != 0));
        std::lock_guard<std::mutex> lock(bitrate_guard_mutex_);
        if (bitrate_monitor_.OnEncodedFrame(size, is_key, BitrateComplianceMonitor::Clock::now()) ==
            BitrateAction::ReopenWithIdr) {
          mft_reopen_for_bitrate_.store(true, std::memory_order_relaxed);
        }
      }
    }
  }
  buffer->Unlock();
  if (recover_amd_hevc_skip_ || trace_amd_hevc_) {
    NoteAmdHevcOutput(inspected ? &hevc_output : nullptr, count, removed, queued);
  }
}

void VideoEncoder::NoteAmdHevcOutput(const HevcOutput* output, size_t raw_size, size_t removed, bool queued) {
  using namespace std::chrono_literals;
  const auto now = HevcSkipRecovery::Clock::now();
  const int target = amd_hevc_target_.load(std::memory_order_relaxed);
  // Gate the heuristic below 0.025 bits per pixel per frame. The congestion
  // controller still owns the target bitrate, including its lowest rates.
  const bool low_rate = 40LL * target < static_cast<int64_t>(width_) * height_ * fps_;
  const bool suspect = low_rate && queued && output && output->tiny_inter;
  const bool request = recover_amd_hevc_skip_ && skip_recovery_.Observe(suspect, now);
  const bool accepted = request && SetOption(CODECAPI_AVEncVideoForceKeyFrame, 1);
  if (!trace_amd_hevc_) return;
  auto& stats = amd_hevc_stats_;
  if (!stats.frames) stats.since = now;
  ++stats.frames;
  stats.raw_bytes += raw_size;
  if (output) {
    ++stats.parsed;
    stats.filler_bytes += output->filler_bytes;
    stats.removed_bytes += removed;
    stats.tiny += output->tiny_inter;
    stats.idr += output->idr;
  }
  stats.requests += request;
  stats.accepted += accepted;
  if (now - stats.since >= 1s) {
    LogAmdHevcOutput();
    stats = {};
  }
}

void VideoEncoder::LogAmdHevcOutput() {
  const auto& stats = amd_hevc_stats_;
  if (!stats.frames) return;
  wchar_t dir[MAX_PATH]{};
  const DWORD length = ::GetTempPathW(MAX_PATH, dir);
  if (!length || length >= MAX_PATH) return;
  const auto path = std::wstring(dir) + L"openremote_remote.log";
  if (FILE* log = _wfsopen(path.c_str(), L"a", _SH_DENYNO)) {
    SYSTEMTIME st{};
    ::GetLocalTime(&st);
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(HevcSkipRecovery::Clock::now() - stats.since);
    std::fprintf(log, "%02u:%02u:%02u.%03u [amd-hevc] pid %lu %dx%d@%d strip %d recover %d target %d window_ms %lld "
                      "frames %u parsed %u raw %zu filler %zu removed %zu tiny %u idr %u requests %u accepted %u\n",
                 st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, ::GetCurrentProcessId(), width_, height_, fps_,
                 strip_amd_hevc_filler_, recover_amd_hevc_skip_, amd_hevc_target_.load(std::memory_order_relaxed),
                 static_cast<long long>(ms.count()), stats.frames, stats.parsed, stats.raw_bytes, stats.filler_bytes,
                 stats.removed_bytes, stats.tiny, stats.idr, stats.requests, stats.accepted);
    std::fclose(log);
  }
}

bool VideoEncoder::SendPicture(const uint8_t* frame, size_t size, int64_t source_us, int64_t pts, bool timed,
                               bool random_access, const Send& send, bool direct) {
  std::function<void()> ready;
  {
    std::lock_guard<std::mutex> lock(display_mutex_);
    if (first_display_time_ >= 0 && (!timed || pts < first_display_time_)) return false;
    if (display_ready_) {
      const bool keyframe = av1_ ? random_access
                                 : (!hevc_ ? (H264NalFlags(frame, size) & 1) != 0
                                           : HasRandomAccessPicture(frame, size, true));
      if (!keyframe) return false;
      ready = std::move(display_ready_);
    }
  }
  // The switch event and the new keyframe reach the pipe after all old output.
  if (ready) ready();
  bool queued;
  if (source_us > 0) {
    const auto marked = MarkFrameTiming(frame, size, hevc_, source_us);
    queued = send(marked.data(), marked.size());
  } else {
    queued = send(frame, size);
  }
  if (!queued) {
    if (direct) direct_keyframe_ = true;
    else SetOption(CODECAPI_AVEncVideoForceKeyFrame, 1);
  }
  return queued;
}

bool VideoEncoder::SetOption(const GUID& key, uint32_t value) {
  if (!codec_) return false;
  std::lock_guard<std::mutex> lock(option_mutex_);
  VARIANT v{};
  v.vt = VT_UI4;
  v.ulVal = value;
  return SUCCEEDED(codec_->SetValue(&key, &v));
}

int64_t VideoEncoder::ReadOption(const GUID& key) {
  if (!codec_) return -1;
  std::lock_guard<std::mutex> lock(option_mutex_);
  VARIANT value{};
  int64_t result = -1;
  if (SUCCEEDED(codec_->GetValue(&key, &value))) {
    if (value.vt == VT_UI4) result = value.ulVal;
    else if (value.vt == VT_I4) result = value.lVal;
    else if (value.vt == VT_BOOL) result = value.boolVal != VARIANT_FALSE;
  }
  ::VariantClear(&value);
  return result;
}

void VideoEncoder::LogMftRate(int requested, bool ok) {
  LogH264Experiment("rate backend=mft requested=%d ok=%d target=%lld peak=%lld", requested, ok,
                    ReadOption(CODECAPI_AVEncCommonMeanBitRate), ReadOption(CODECAPI_AVEncCommonMaxBitRate));
}

void VideoEncoder::Common(IMFMediaType* type, const GUID& codec) const {
  type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
  type->SetGUID(MF_MT_SUBTYPE, codec);
  ::MFSetAttributeSize(type, MF_MT_FRAME_SIZE, width_, height_);
  ::MFSetAttributeRatio(type, MF_MT_FRAME_RATE, fps_, 1);
  ::MFSetAttributeRatio(type, MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
  type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
  if (h264_experiment_ != H264Backend::Default) {
    type->SetUINT32(MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709);
    type->SetUINT32(MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709);
  }
  type->SetUINT32(MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709);
  type->SetUINT32(MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235);
}

bool VideoEncoder::Normalize(const uint8_t* b, size_t n, const uint8_t** out, size_t* out_size) {
  if (IsAnnexB(b, n)) {
    *out = b;
    *out_size = n;
    return true;
  }
  annex_.clear();
  size_t i = 0;
  while (i + 4 <= n) {
    const uint32_t length = (uint32_t{b[i]} << 24) | (uint32_t{b[i + 1]} << 16) | (uint32_t{b[i + 2]} << 8) | b[i + 3];
    i += 4;
    if (!length || length > n - i) return false;
    const uint8_t code[4] = {0, 0, 0, 1};
    annex_.insert(annex_.end(), code, code + 4);
    annex_.insert(annex_.end(), b + i, b + i + length);
    i += length;
  }
  *out = annex_.data();
  *out_size = annex_.size();
  return i == n;
}

bool VideoEncoder::NormalizeAv1(const uint8_t* bytes, size_t size, bool clean,
                                const uint8_t** output, size_t* output_size, bool* random_access) {
  constexpr size_t limit = (4u << 20) - 8;
  if (size > limit) return false;
  bool sequence = false, picture = false;
  size_t offset = 0, delimiter = 0;
  size_t sequence_begin = 0, sequence_end = 0;
  while (offset < size) {
    const size_t begin = offset;
    const uint8_t header = bytes[offset++];
    if ((header & 0x83) != 2) return false;
    if ((header & 4) && (offset == size || (bytes[offset++] & 7) != 0)) return false;
    size_t length = 0;
    bool sized = false;
    for (int shift = 0; shift < 28 && offset < size; shift += 7) {
      const uint8_t value = bytes[offset++];
      length |= size_t(value & 0x7f) << shift;
      if (!(value & 0x80)) {
        sized = true;
        break;
      }
    }
    if (!sized || length > size - offset) return false;
    const int type = (header >> 3) & 15;
    if (type == 1) {
      if (!length || (bytes[offset] >> 5) != 0) return false;  // Main profile.
      sequence = true;
      sequence_begin = begin;
      sequence_end = offset + length;
    }
    if ((type == 3 || type == 6) && length) picture = true;
    if (type == 2 && begin == 0) delimiter = offset + length;
    offset += length;
  }
  if (sequence) av1_sequence_.assign(bytes + sequence_begin, bytes + sequence_end);
  if (!picture || av1_sequence_.empty()) return false;
  *random_access = clean || sequence;
  if (clean && !sequence) {
    if (av1_sequence_.size() > limit - size) return false;
    annex_.assign(bytes, bytes + delimiter);
    annex_.insert(annex_.end(), av1_sequence_.begin(), av1_sequence_.end());
    annex_.insert(annex_.end(), bytes + delimiter, bytes + size);
    bytes = annex_.data();
    size = annex_.size();
  }
  *output = bytes;
  *output_size = size;
  return true;
}

bool VideoEncoder::Drain(const Send& send) {
  while (true) {
    ComPtr<IMFSample> owned;
    HRESULT status;
    if (!TryProcessOutput(owned, status)) return true;
    if (status == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
    if (status == MF_E_TRANSFORM_STREAM_CHANGE) {
      ComPtr<IMFMediaType> change;
      if (FAILED(encoder_->GetOutputAvailableType(0, 0, &change)) ||
          FAILED(encoder_->SetOutputType(0, change.Get(), 0))) {
        return false;
      }
      encoder_->GetOutputStreamInfo(0, &info_);
      continue;
    }
    if (FAILED(status)) {
      error_ = Failure("H.264 output", status);
      return false;
    }
    if (owned) Publish(owned.Get(), send);
  }
}

bool ProbeHevcEncoder() {
  Foundation foundation;
  if (!foundation.ok()) return false;
  ComPtr<ID3D11Device> device;
  ::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                      D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                      nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, nullptr);
  if (device) {
    VideoEncoder encoder(1280, 720, 30, 2000000, true, [](const uint8_t*, size_t) { return true; }, device.Get(), true);
    if (encoder.ok()) return true;
  }
  VideoEncoder encoder(1280, 720, 30, 2000000, true, [](const uint8_t*, size_t) { return true; }, nullptr, true);
  return encoder.ok();
}

}  // namespace media_internal

GpuAdapterInfo QueryGpuAdapterInfo(ID3D11Device* device) {
  GpuAdapterInfo info;
  ComPtr<IDXGIAdapter> adapter;
  if (device) {
    ComPtr<IDXGIDevice> dxgi;
    if (SUCCEEDED(device->QueryInterface(IID_PPV_ARGS(&dxgi)))) {
      dxgi->GetAdapter(&adapter);
    }
  }
  if (!adapter) {
    ComPtr<IDXGIFactory1> factory;
    if (SUCCEEDED(::CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) {
      ComPtr<IDXGIAdapter1> fallback;
      for (UINT i = 0;; ++i) {
        ComPtr<IDXGIAdapter1> cand;
        if (FAILED(factory->EnumAdapters1(i, &cand))) break;
        DXGI_ADAPTER_DESC1 desc1{};
        if (FAILED(cand->GetDesc1(&desc1))) continue;
        if (!fallback) fallback = cand;
        if ((desc1.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) == 0) {
          adapter = cand;
          break;
        }
      }
      if (!adapter) adapter = fallback;
    }
  }
  if (!adapter) return info;
  DXGI_ADAPTER_DESC desc{};
  if (SUCCEEDED(adapter->GetDesc(&desc))) {
    info.name = media_internal::WideToUtf8Local(desc.Description);
    info.vendor_id = desc.VendorId;
  }
  LARGE_INTEGER umd_version{};
  if (SUCCEEDED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &umd_version))) {
    info.driver_version = media_internal::FormatDriverVersion(umd_version);
  }
  return info;
}

bool CanEncodeH264() {
  // Only success is kept: a failed probe (see CanEncodeHevc) is tried again.
  static std::atomic<bool> supported{false};
  if (supported) return true;
  bool hardware = false;
  std::thread([&hardware] {
    media_internal::Foundation foundation;
    if (!foundation.ok()) return;
    ComPtr<ID3D11Device> device;
    ::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                        D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                        nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, nullptr);
    if (device) {
      media_internal::VideoEncoder encoder(1280, 720, 30, 2000000, true,
                                          [](const uint8_t*, size_t) { return true; }, device.Get());
      if (encoder.ok() && encoder.hardware()) {
        hardware = true;
        return;
      }
    }
    media_internal::VideoEncoder encoder(1280, 720, 30, 2000000, true,
                                        [](const uint8_t*, size_t) { return true; });
    hardware = encoder.ok() && encoder.hardware();
  }).join();
  if (hardware) supported = true;
  return hardware;
}

bool ListsGpuEncoder(bool hevc) {
  static std::mutex cache_mutex;
  static std::optional<bool> cached_h264;
  static std::optional<bool> cached_hevc;
  auto& slot = hevc ? cached_hevc : cached_h264;
  {
    std::lock_guard<std::mutex> lock(cache_mutex);
    if (slot.has_value()) return *slot;
  }
  bool listed = false;
  std::thread([&listed, hevc] {
    media_internal::Foundation foundation;
    if (!foundation.ok()) return;
    MFT_REGISTER_TYPE_INFO output{MFMediaType_Video, hevc ? MFVideoFormat_HEVC : MFVideoFormat_H264};
    IMFActivate** list = nullptr;
    UINT32 count = 0;
    if (SUCCEEDED(::MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, MFT_ENUM_FLAG_HARDWARE | MFT_ENUM_FLAG_SORTANDFILTER, nullptr,
                              &output, &list, &count))) {
      for (UINT32 i = 0; i < count; ++i) list[i]->Release();
      ::CoTaskMemFree(list);
      listed = count > 0;
    }
    if (!listed) {
      const auto gpu = QueryGpuAdapterInfo();
      const auto flags = media_internal::ReadRuntimeEncoderFlags();
      const auto chain = media_internal::PlanEncoderBackends(
          media_internal::GpuVendorFromId(gpu.vendor_id), hevc, false, 0, true, true, flags);
      for (const auto backend : chain) {
        if (media_internal::IsDirectBackend(backend) && media_internal::DirectRuntimePresent(backend)) {
          listed = true;
          break;
        }
      }
    }
  }).join();
  std::lock_guard<std::mutex> lock(cache_mutex);
  slot = listed;
  return listed;
}

namespace {
std::atomic<bool> g_hevc_opened{false};
std::atomic<bool> g_desk_hevc{false};
}  // namespace

bool CanEncodeHevc() {
  if (g_hevc_opened || g_desk_hevc) return true;
  bool opened = false;
  std::thread([&opened] { opened = media_internal::ProbeHevcEncoder(); }).join();
  if (opened) g_hevc_opened = true;
  return opened;
}

void NoteDeskHevc(bool supported) { g_desk_hevc = supported; }

bool CanEncodeHevcColor(uint8_t color) {
  static std::mutex cache_mutex;
  static std::map<uint8_t, bool> cache;
  {
    std::lock_guard<std::mutex> lock(cache_mutex);
    if (auto it = cache.find(color); it != cache.end()) return it->second;
  }
  bool supported = false;
  std::thread([&] {
    media_internal::Foundation foundation;
    if (!foundation.ok()) return;
    ComPtr<ID3D11Device> device;
    if (FAILED(::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                                  D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                  nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, nullptr))) return;
    media_internal::VideoEncoder encoder(640, 480, 30, 2'000'000, true,
        [](const uint8_t*, size_t) { return true; }, device.Get(), true, false, color);
    supported = encoder.ok() && encoder.hardware() && encoder.gpu_input();
  }).join();
  std::lock_guard<std::mutex> lock(cache_mutex);
  cache[color] = supported;
  return supported;
}

bool CanEncodeAv1() {
  static const bool supported = [] {
    bool encoded = false;
    std::thread([&encoded] {
      media_internal::Foundation foundation;
      if (!foundation.ok()) return;
      std::atomic<bool> picture{false};
      auto send = [&picture](const uint8_t*, size_t) { picture = true; return true; };
      constexpr int width = 1280, height = 720;
      constexpr UINT flags = D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT;
      ComPtr<ID3D11Device> device;
      ::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION,
                         &device, nullptr, nullptr);
      const std::vector<uint8_t> frame(width * height * 3 / 2, 128);
      {
        media_internal::VideoEncoder encoder(width, height, 30, 2000000, true, send, device.Get(), false, true);
        ComPtr<ID3D11Texture2D> texture;
        if (encoder.ok() && device && encoder.gpu_input()) {
          D3D11_TEXTURE2D_DESC desc{};
          desc.Width = width;
          desc.Height = height;
          desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
          desc.Format = DXGI_FORMAT_NV12;
          desc.BindFlags = D3D11_BIND_VIDEO_ENCODER;
          D3D11_SUBRESOURCE_DATA data{frame.data(), width, 0};
          device->CreateTexture2D(&desc, &data, &texture);
        }
        for (int i = 0; encoder.ok() && i < 16 && !picture; ++i) {
          if (!(texture ? encoder.EncodeTexture(texture.Get()) : encoder.Encode(frame))) break;
          std::this_thread::sleep_for(std::chrono::milliseconds(12));
        }
      }
      if (!picture && device) {
        media_internal::VideoEncoder encoder(width, height, 30, 2000000, true, send, nullptr, false, true);
        for (int i = 0; encoder.ok() && i < 16 && !picture; ++i) {
          if (!encoder.Encode(frame)) break;
          std::this_thread::sleep_for(std::chrono::milliseconds(12));
        }
      }
      encoded = picture.load();
    }).join();
    return encoded;
  }();
  return supported;
}

}  // namespace openremote_native
