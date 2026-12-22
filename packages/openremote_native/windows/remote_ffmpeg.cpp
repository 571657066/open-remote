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

#include "remote_ffmpeg.h"

#include <cstdlib>
#include <string>
#include <utility>

#ifdef OPENREMOTE_FFMPEG_SDK
#include "amf_session.h"
#include "h264_experiment.h"

#include <core/Debug.h>
#include <core/Trace.h>

#include <iterator>
#include <vector>

// FFmpeg's header names AMF's C types, which C++ keeps in a namespace.
using amf::AMF_MEMORY_TYPE;
using amf::AMF_SURFACE_FORMAT;
using amf::AMFContext;
using amf::AMFFactory;

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_amf.h>
#include <libavutil/hwcontext_d3d11va.h>
}
#endif

namespace openremote_native::media_internal {

bool FfmpegEncoder::Selected() {
  return false;
}

#ifdef OPENREMOTE_FFMPEG_SDK
namespace {

#define FF_AVUTIL_FUNCTIONS(X) \
  X(avutil_version) X(av_buffer_create) X(av_buffer_ref) X(av_buffer_unref) \
  X(av_frame_alloc) X(av_frame_free) X(av_frame_unref) X(av_dict_set) X(av_dict_free) \
  X(av_hwdevice_ctx_alloc) X(av_hwdevice_ctx_init) X(av_hwdevice_ctx_create_derived) \
  X(av_hwframe_ctx_alloc) X(av_hwframe_ctx_init) X(av_hwframe_ctx_create_derived) \
  X(av_hwframe_get_buffer) X(av_hwframe_map)
#define FF_AVCODEC_FUNCTIONS(X) \
  X(avcodec_version) X(avcodec_find_encoder_by_name) X(avcodec_alloc_context3) X(avcodec_open2) \
  X(avcodec_free_context) X(avcodec_send_frame) X(avcodec_receive_packet) \
  X(av_packet_alloc) X(av_packet_free) X(av_packet_unref)

struct FfmpegApi {
#define FF_DECLARE(name) decltype(&::name) name = nullptr;
  FF_AVUTIL_FUNCTIONS(FF_DECLARE)
  FF_AVCODEC_FUNCTIONS(FF_DECLARE)
#undef FF_DECLARE
  HMODULE avutil = nullptr;
  HMODULE avcodec = nullptr;

  // From the ffmpeg directory beside this executable, which may be the app or
  // the desktop helper.
  bool Load() {
    wchar_t path[32768];
    const DWORD length = ::GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
    if (!length || length == std::size(path)) return false;
    std::wstring directory(path, length);
    directory.resize(directory.find_last_of(L'\\') + 1);
    directory += L"ffmpeg\\";
    constexpr DWORD search = LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32;
    avutil = ::LoadLibraryExW((directory + L"avutil-60.dll").c_str(), nullptr, search);
    avcodec = avutil ? ::LoadLibraryExW((directory + L"avcodec-62.dll").c_str(), nullptr, search) : nullptr;
    if (!avcodec) return false;
#define FF_LOAD(name) name = std::bit_cast<decltype(name)>(::GetProcAddress(library, #name)); if (!name) return false;
    HMODULE library = avutil;
    FF_AVUTIL_FUNCTIONS(FF_LOAD)
    library = avcodec;
    FF_AVCODEC_FUNCTIONS(FF_LOAD)
#undef FF_LOAD
    // Public structs are read through these headers.
    return avutil_version() >> 16 == LIBAVUTIL_VERSION_MAJOR && avutil_version() >= LIBAVUTIL_VERSION_INT &&
           avcodec_version() >> 16 == LIBAVCODEC_VERSION_MAJOR && avcodec_version() >= LIBAVCODEC_VERSION_INT;
  }

  ~FfmpegApi() {
    if (avcodec) ::FreeLibrary(avcodec);
    if (avutil) ::FreeLibrary(avutil);
  }
};

#undef FF_AVUTIL_FUNCTIONS
#undef FF_AVCODEC_FUNCTIONS

// The AMF wrappers read the bitrate only when it opens. FFmpeg takes the factory from
// its public AMF device context, so this one keeps the encoder it hands out and
// the bitrate can be set on it directly.
class KeepingFactory final : public amf::AMFFactory {
 public:
  amf::AMFFactory* real = nullptr;
  amf::AMFComponentPtr encoder;

  AMF_RESULT AMF_STD_CALL CreateComponent(amf::AMFContext* context, const wchar_t* id,
                                          amf::AMFComponent** component) override {
    const AMF_RESULT result = real->CreateComponent(context, id, component);
    if (result == AMF_OK) encoder = *component;
    return result;
  }
  AMF_RESULT AMF_STD_CALL CreateContext(amf::AMFContext** context) override { return real->CreateContext(context); }
  AMF_RESULT AMF_STD_CALL SetCacheFolder(const wchar_t* path) override { return real->SetCacheFolder(path); }
  const wchar_t* AMF_STD_CALL GetCacheFolder() override { return real->GetCacheFolder(); }
  AMF_RESULT AMF_STD_CALL GetDebug(amf::AMFDebug** debug) override { return real->GetDebug(debug); }
  AMF_RESULT AMF_STD_CALL GetTrace(amf::AMFTrace** trace) override { return real->GetTrace(trace); }
  AMF_RESULT AMF_STD_CALL GetPrograms(amf::AMFPrograms** programs) override { return real->GetPrograms(programs); }
};

void ReleaseTexture(void*, uint8_t* texture) { reinterpret_cast<ID3D11Texture2D*>(texture)->Release(); }

struct Setting {
  const char* key;
  const char* value;
};
struct Vendor {
  UINT id;
  const char* hevc_codec;
  const char* h264_codec;
  const char* name;
  const char* backend;
  std::vector<Setting> settings;
  std::vector<Setting> h264_settings;
};

const Vendor kVendors[] = {
    // As AmdAmfEncoder. "aud" has to be given: its default of -1 counts as on.
    {0x1002, "hevc_amf", "h264_amf", "AMD AMF via FFmpeg", "ffmpeg-amf",
     {{"usage", "ultralowlatency"}, {"quality", "speed"}, {"rc", "cbr"}, {"latency", "1"}, {"async_depth", "1"},
      {"forced_idr", "1"}, {"aud", "0"}, {"preanalysis", "0"}, {"preencode", "0"}, {"filler_data", "0"},
      {"skip_frame", "0"}}, {{"frame_skipping", "0"}, {"header_spacing", "0"}}},
    {0x10de, "hevc_nvenc", "h264_nvenc", "NVIDIA NVENC via FFmpeg", "ffmpeg-nvenc",
     {{"preset", "p1"}, {"tune", "ull"}, {"rc", "cbr"}, {"zerolatency", "1"}, {"delay", "0"}, {"rc-lookahead", "0"},
      {"forced-idr", "1"}}, {}},
    {0x8086, "hevc_qsv", "h264_qsv", "Intel Quick Sync via FFmpeg", "ffmpeg-qsv",
     {{"low_power", "1"}, {"async_depth", "1"}, {"forced_idr", "1"}, {"pic_timing_sei", "0"}}, {{"preset", "veryfast"}}},
};

const Vendor* VendorOf(ID3D11Device* device) {
  Microsoft::WRL::ComPtr<IDXGIDevice> dxgi;
  Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
  DXGI_ADAPTER_DESC desc{};
  if (!device || FAILED(device->QueryInterface(IID_PPV_ARGS(&dxgi))) || FAILED(dxgi->GetAdapter(&adapter)) ||
      FAILED(adapter->GetDesc(&desc))) return nullptr;
  for (const auto& vendor : kVendors) {
    if (vendor.id == desc.VendorId) return &vendor;
  }
  return nullptr;
}

bool StartsWithParameterSets(const uint8_t* data, size_t size, bool hevc) {
  for (size_t i = 0; i + 3 < size; ++i) {
    if (data[i] || data[i + 1] || data[i + 2] != 1) continue;
    const int type = hevc ? (data[i + 3] >> 1) & 63 : data[i + 3] & 31;
    if (type == (hevc ? 32 : 7)) return true;  // VPS or SPS
    if (hevc ? type < 32 : type >= 1 && type <= 5) return false;
  }
  return false;
}

}  // namespace

struct FfmpegEncoder::Impl {
  // FFmpeg's objects are freed in the destructor, before all of these.
  FfmpegApi api;
  AmfSession session;
  KeepingFactory factory;
  AmfRate rate;
  const Vendor* vendor = nullptr;
  int frame_rate = 0;
  bool hevc = true;
  Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;  // Intel only
  AVBufferRef* d3d = nullptr;
  AVBufferRef* frames = nullptr;
  AVBufferRef* device = nullptr;
  AVBufferRef* intel_frames = nullptr;
  AVCodecContext* codec = nullptr;
  AVFrame* frame = nullptr;
  AVFrame* mapped = nullptr;
  AVPacket* packet = nullptr;
  std::vector<uint8_t> with_headers;

  bool amd() const { return vendor->id == 0x1002; }
  bool nvidia() const { return vendor->id == 0x10de; }
  bool intel() const { return vendor->id == 0x8086; }

  ~Impl() {
    if (codec) api.avcodec_free_context(&codec);
    if (packet) api.av_packet_free(&packet);
    if (mapped) api.av_frame_free(&mapped);
    if (frame) api.av_frame_free(&frame);
    if (intel_frames) api.av_buffer_unref(&intel_frames);
    if (frames) api.av_buffer_unref(&frames);
    factory.encoder.Release();
    if (device) api.av_buffer_unref(&device);
    if (d3d) api.av_buffer_unref(&d3d);
  }

  bool Open(ID3D11Device* capture, int width, int height, int fps, int bitrate, std::string* fail_reason) {
    vendor = VendorOf(capture);
    frame_rate = fps;
    if (!vendor) {
      if (fail_reason) *fail_reason = "unsupported_adapter";
      return false;
    }
    if (!api.Load()) {
      if (fail_reason) *fail_reason = "dll_missing";
      return false;
    }
    if (!OpenFrames(capture, width, height) || !OpenDevice() || !OpenCodec(width, height, bitrate)) {
      if (fail_reason) *fail_reason = "open_failed";
      return false;
    }
    return true;
  }

  // FFmpeg wants a frame pool description with D3D11 input. Only Intel takes
  // textures from it; elsewhere the capture's own textures go in as they are.
  bool OpenFrames(ID3D11Device* capture, int width, int height) {
    d3d = api.av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
    if (!d3d) return false;
    capture->AddRef();  // FFmpeg releases it.
    static_cast<AVD3D11VADeviceContext*>(reinterpret_cast<AVHWDeviceContext*>(d3d->data)->hwctx)->device = capture;
    if (api.av_hwdevice_ctx_init(d3d) < 0 || !(frames = api.av_hwframe_ctx_alloc(d3d))) return false;
    auto* pool = reinterpret_cast<AVHWFramesContext*>(frames->data);
    pool->format = AV_PIX_FMT_D3D11;
    pool->sw_format = AV_PIX_FMT_NV12;
    pool->width = intel() ? (width + 31) & ~31 : width;
    pool->height = intel() ? (height + 31) & ~31 : height;
    static_cast<AVD3D11VAFramesContext*>(pool->hwctx)->BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_VIDEO_ENCODER;
    if (intel()) capture->GetImmediateContext(&context);
    return api.av_hwframe_ctx_init(frames) >= 0;
  }

  bool OpenDevice() {
    if (nvidia()) return (device = api.av_buffer_ref(d3d)) != nullptr;
    if (intel()) {
      return api.av_hwdevice_ctx_create_derived(&device, AV_HWDEVICE_TYPE_QSV, d3d, 0) >= 0 &&
             api.av_hwframe_ctx_create_derived(&intel_frames, AV_PIX_FMT_QSV, device, frames,
                                               AV_HWFRAME_MAP_READ | AV_HWFRAME_MAP_DIRECT) >= 0;
    }
    auto* hardware = reinterpret_cast<AVHWDeviceContext*>(d3d->data);
    if (!session.Open(static_cast<AVD3D11VADeviceContext*>(hardware->hwctx)->device) ||
        !(device = api.av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_AMF))) return false;
    auto* amd_device = static_cast<AVAMFDeviceContext*>(reinterpret_cast<AVHWDeviceContext*>(device->data)->hwctx);
    factory.real = session.factory;
    amd_device->factory = &factory;
    amd_device->version = static_cast<int64_t>(session.version);
    amd_device->memory_type = amf::AMF_MEMORY_DX11;
    session.context->Acquire();  // FFmpeg releases it.
    amd_device->context = session.context;
    return api.av_hwdevice_ctx_init(device) >= 0;
  }

  bool OpenCodec(int width, int height, int bitrate) {
    const AVCodec* encoder = api.avcodec_find_encoder_by_name(hevc ? vendor->hevc_codec : vendor->h264_codec);
    if (!encoder || !(codec = api.avcodec_alloc_context3(encoder)) || !(frame = api.av_frame_alloc()) ||
        !(mapped = api.av_frame_alloc()) || !(packet = api.av_packet_alloc())) return false;
    codec->hw_frames_ctx = api.av_buffer_ref(intel() ? intel_frames : frames);
    codec->hw_device_ctx = api.av_buffer_ref(device);
    if (!codec->hw_frames_ctx || !codec->hw_device_ctx) return false;
    codec->pix_fmt = intel() ? AV_PIX_FMT_QSV : AV_PIX_FMT_D3D11;
    codec->sw_pix_fmt = AV_PIX_FMT_NV12;
    codec->width = width;
    codec->height = height;
    codec->framerate = {frame_rate, 1};
    codec->time_base = {1, 10000000};
    codec->max_b_frames = 0;
    codec->refs = 1;
    codec->gop_size = frame_rate * 60;
    codec->flags |= AV_CODEC_FLAG_LOW_DELAY;
    StageBitrate(bitrate);
    if (!hevc) {
      codec->profile = AV_PROFILE_H264_HIGH;
      codec->level = H264Level(width, height, frame_rate, bitrate);
      codec->colorspace = AVCOL_SPC_BT709;
      codec->color_primaries = AVCOL_PRI_BT709;
      codec->color_trc = AVCOL_TRC_BT709;
      codec->color_range = AVCOL_RANGE_MPEG;
    }
    AVDictionary* options = nullptr;
    bool options_ok = true;
    auto set = [&](const Setting& setting) {
      if (api.av_dict_set(&options, setting.key, setting.value, 0) < 0) options_ok = false;
    };
    for (const auto& setting : vendor->settings) {
      if (hevc || std::string_view(setting.key) != "skip_frame") set(setting);
    }
    if (!hevc) {
      for (const auto& setting : vendor->h264_settings) set(setting);
    } else if (intel()) {
      set({"gpb", "0"});
    }
    const bool opened = options_ok && api.avcodec_open2(codec, encoder, &options) >= 0 && !options;
    api.av_dict_free(&options);
    return opened && (!amd() || CheckAmd(bitrate));
  }

  // FFmpeg only logs a setting that AMD's driver refuses.
  bool CheckAmd(int bitrate) {
    auto& e = factory.encoder;
    const auto& p = AmfProperties(hevc);
    return e && rate.Set(e, p, bitrate) &&
           (hevc ? CheckAmfPreset(e, p) : CheckH264Amf(e, frame_rate, bitrate, true));
  }

  void StageBitrate(int bitrate) {
    codec->bit_rate = codec->rc_max_rate = bitrate;
    // One picture's worth. Unset, FFmpeg gives NVENC a two-second buffer.
    if (nvidia()) codec->rc_buffer_size = bitrate / frame_rate;
  }

  // NVENC and Quick Sync pick the new rate up with the next picture. Our build
  // of FFmpeg has them do so without a keyframe; if the driver refuses, Quick
  // Sync fails that picture and NVENC stays at the old rate.
  bool SetBitrate(int bitrate) {
    if (amd()) {
      const bool ok = rate.Set(factory.encoder, AmfProperties(hevc), bitrate);
      if (!hevc) LogH264AmfRate(factory.encoder, true, bitrate, ok);
      return ok;
    }
    StageBitrate(bitrate);
    return true;
  }

  // The capture's texture itself, held until FFmpeg lets go of the frame.
  bool Wrap(ID3D11Texture2D* texture) {
    texture->AddRef();
    frame->buf[0] = api.av_buffer_create(reinterpret_cast<uint8_t*>(texture), 1, ReleaseTexture, nullptr, 0);
    if (!frame->buf[0]) {
      texture->Release();
      return false;
    }
    frame->data[0] = reinterpret_cast<uint8_t*>(texture);  // data[1] is the array slice: 0
    frame->hw_frames_ctx = api.av_buffer_ref(frames);
    frame->format = AV_PIX_FMT_D3D11;
    return frame->hw_frames_ctx != nullptr;
  }

  // Quick Sync needs both sides in multiples of 32 (1080 lines are not), so
  // the picture is copied on the GPU into a texture of FFmpeg's pool.
  bool CopyForIntel(ID3D11Texture2D* texture) {
    if (api.av_hwframe_get_buffer(frames, frame, 0) < 0) return false;
    context->CopySubresourceRegion(reinterpret_cast<ID3D11Texture2D*>(frame->data[0]),
                                   static_cast<UINT>(reinterpret_cast<uintptr_t>(frame->data[1])), 0, 0, 0, texture, 0,
                                   nullptr);
    mapped->format = AV_PIX_FMT_QSV;
    mapped->hw_frames_ctx = api.av_buffer_ref(intel_frames);
    return mapped->hw_frames_ctx &&
           api.av_hwframe_map(mapped, frame, AV_HWFRAME_MAP_READ | AV_HWFRAME_MAP_DIRECT) >= 0;
  }

  bool Submit(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr) {
    if (!(intel() ? CopyForIntel(texture) : Wrap(texture))) return false;
    AVFrame* input = intel() ? mapped : frame;
    input->width = codec->width;
    input->height = codec->height;
    input->pts = pts;
    input->duration = duration;
    input->pict_type = idr ? AV_PICTURE_TYPE_I : AV_PICTURE_TYPE_NONE;
    // Blocks until the picture is encoded: no encoder here holds one back.
    return api.avcodec_send_frame(codec, input) >= 0;
  }

  bool Encode(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr, const Output& output) {
    const bool submitted = Submit(texture, pts, duration, idr);
    api.av_frame_unref(mapped);
    api.av_frame_unref(frame);
    if (!submitted || api.avcodec_receive_packet(codec, packet) < 0) return false;
    // Quick Sync counts in 90 kHz, so its timestamps come back rounded.
    const bool matches = std::llabs(packet->pts - pts) < 1000 && packet->size > 0;
    if (matches) {
      const uint8_t* data = packet->data;
      auto size = static_cast<size_t>(packet->size);
      // Some Quick Sync drivers leave the headers off a requested keyframe.
      if (intel() && (packet->flags & AV_PKT_FLAG_KEY) && !StartsWithParameterSets(data, size, hevc) && codec->extradata) {
        with_headers.assign(codec->extradata, codec->extradata + codec->extradata_size);
        with_headers.insert(with_headers.end(), data, data + size);
        data = with_headers.data();
        size = with_headers.size();
      }
      output(data, size);
    }
    api.av_packet_unref(packet);
    return matches;
  }
};

bool FfmpegEncoder::Available() {
  wchar_t path[32768];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
  if (!length || length == std::size(path)) return false;
  std::wstring directory(path, length);
  const auto slash = directory.find_last_of(L'\\');
  if (slash == std::wstring::npos) return false;
  directory.resize(slash + 1);
  directory += L"ffmpeg\\";
  return ::GetFileAttributesW((directory + L"avutil-60.dll").c_str()) != INVALID_FILE_ATTRIBUTES &&
         ::GetFileAttributesW((directory + L"avcodec-62.dll").c_str()) != INVALID_FILE_ATTRIBUTES;
}

std::unique_ptr<FfmpegEncoder> FfmpegEncoder::Open(ID3D11Device* device, int width, int height, int fps, int bitrate,
                                                   bool hevc, std::string* fail_reason) {
  auto state = std::make_unique<Impl>();
  state->hevc = hevc;
  if (!state->Open(device, width, height, fps, bitrate, fail_reason)) return nullptr;
  return std::unique_ptr<FfmpegEncoder>(new FfmpegEncoder(std::move(state)));
}

const char* FfmpegEncoder::name() const { return impl_->vendor->name; }
const char* FfmpegEncoder::backend_name() const { return impl_->vendor->backend; }

bool FfmpegEncoder::Encode(ID3D11Texture2D* texture, int64_t pts, int64_t duration, bool idr, const Output& output) {
  return impl_->Encode(texture, pts, duration, idr, output);
}

bool FfmpegEncoder::SetBitrate(int bitrate) { return impl_->SetBitrate(bitrate); }

#else

struct FfmpegEncoder::Impl {};

bool FfmpegEncoder::Available() { return false; }
std::unique_ptr<FfmpegEncoder> FfmpegEncoder::Open(ID3D11Device*, int, int, int, int, bool, std::string* fail_reason) {
  if (fail_reason) *fail_reason = "sdk_disabled";
  return nullptr;
}
const char* FfmpegEncoder::name() const { return ""; }
const char* FfmpegEncoder::backend_name() const { return ""; }
bool FfmpegEncoder::Encode(ID3D11Texture2D*, int64_t, int64_t, bool, const Output&) { return false; }
bool FfmpegEncoder::SetBitrate(int) { return false; }

#endif

FfmpegEncoder::FfmpegEncoder(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}
FfmpegEncoder::~FfmpegEncoder() = default;

}  // namespace openremote_native::media_internal
