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

#include <d3d11.h>
#include <dxgi.h>
#include <wrl/client.h>

#include <components/VideoEncoderHEVC.h>
#include <components/VideoEncoderVCE.h>
#include <core/Factory.h>

#include <algorithm>
#include <bit>

namespace openremote_native::media_internal {

// AMD's runtime and a context on the capture device.
struct AmfSession {
  HMODULE runtime = nullptr;
  amf::AMFFactory* factory = nullptr;
  amf::AMFContextPtr context;
  amf_uint64 version = 0;

  bool Open(ID3D11Device* device) {
    Microsoft::WRL::ComPtr<IDXGIDevice> dxgi;
    Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
    DXGI_ADAPTER_DESC desc{};
    if (!device || FAILED(device->QueryInterface(IID_PPV_ARGS(&dxgi))) || FAILED(dxgi->GetAdapter(&adapter)) ||
        FAILED(adapter->GetDesc(&desc)) || desc.VendorId != 0x1002) return false;
    runtime = ::LoadLibraryExW(L"amfrt64.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!runtime) return false;
    const auto init = std::bit_cast<AMFInit_Fn>(::GetProcAddress(runtime, AMF_INIT_FUNCTION_NAME));
    const auto query = std::bit_cast<AMFQueryVersion_Fn>(::GetProcAddress(runtime, AMF_QUERY_VERSION_FUNCTION_NAME));
    return init && query && query(&version) == AMF_OK &&
           init((std::min)(version, static_cast<amf_uint64>(AMF_FULL_VERSION)), &factory) == AMF_OK && factory &&
           factory->CreateContext(&context) == AMF_OK && context && context->InitDX11(device) == AMF_OK;
  }

  ~AmfSession() {
    if (context) context->Terminate();
    context.Release();
    if (runtime) ::FreeLibrary(runtime);
  }
};


struct AmfCodec {
  const wchar_t *component, *usage, *quality, *control, *size, *fps, *latency, *output, *refs, *gop;
  const wchar_t *analysis, *preencode, *filler, *skip, *timeout, *force, *header, *pps, *target, *peak, *vbv;
  amf_int64 ull, speed, cbr, whole_frame, idr;
};

inline const AmfCodec& AmfProperties(bool hevc) {
  static const AmfCodec h264{
      AMFVideoEncoderVCE_AVC, AMF_VIDEO_ENCODER_USAGE, AMF_VIDEO_ENCODER_QUALITY_PRESET,
      AMF_VIDEO_ENCODER_RATE_CONTROL_METHOD, AMF_VIDEO_ENCODER_FRAMESIZE, AMF_VIDEO_ENCODER_FRAMERATE,
      AMF_VIDEO_ENCODER_LOWLATENCY_MODE, AMF_VIDEO_ENCODER_OUTPUT_MODE, AMF_VIDEO_ENCODER_MAX_NUM_REFRAMES,
      AMF_VIDEO_ENCODER_IDR_PERIOD, AMF_VIDEO_ENCODER_PRE_ANALYSIS_ENABLE, AMF_VIDEO_ENCODER_PREENCODE_ENABLE,
      AMF_VIDEO_ENCODER_FILLER_DATA_ENABLE, AMF_VIDEO_ENCODER_RATE_CONTROL_SKIP_FRAME_ENABLE,
      AMF_VIDEO_ENCODER_QUERY_TIMEOUT, AMF_VIDEO_ENCODER_FORCE_PICTURE_TYPE, AMF_VIDEO_ENCODER_INSERT_SPS,
      AMF_VIDEO_ENCODER_INSERT_PPS, AMF_VIDEO_ENCODER_TARGET_BITRATE, AMF_VIDEO_ENCODER_PEAK_BITRATE,
      AMF_VIDEO_ENCODER_VBV_BUFFER_SIZE, AMF_VIDEO_ENCODER_USAGE_ULTRA_LOW_LATENCY,
      AMF_VIDEO_ENCODER_QUALITY_PRESET_SPEED, AMF_VIDEO_ENCODER_RATE_CONTROL_METHOD_CBR,
      AMF_VIDEO_ENCODER_OUTPUT_MODE_FRAME, AMF_VIDEO_ENCODER_PICTURE_TYPE_IDR};
  static const AmfCodec h265{
      AMFVideoEncoder_HEVC, AMF_VIDEO_ENCODER_HEVC_USAGE, AMF_VIDEO_ENCODER_HEVC_QUALITY_PRESET,
      AMF_VIDEO_ENCODER_HEVC_RATE_CONTROL_METHOD, AMF_VIDEO_ENCODER_HEVC_FRAMESIZE, AMF_VIDEO_ENCODER_HEVC_FRAMERATE,
      AMF_VIDEO_ENCODER_HEVC_LOWLATENCY_MODE, AMF_VIDEO_ENCODER_HEVC_OUTPUT_MODE, AMF_VIDEO_ENCODER_HEVC_MAX_NUM_REFRAMES,
      AMF_VIDEO_ENCODER_HEVC_GOP_SIZE, AMF_VIDEO_ENCODER_HEVC_PRE_ANALYSIS_ENABLE, AMF_VIDEO_ENCODER_HEVC_PREENCODE_ENABLE,
      AMF_VIDEO_ENCODER_HEVC_FILLER_DATA_ENABLE, AMF_VIDEO_ENCODER_HEVC_RATE_CONTROL_SKIP_FRAME_ENABLE,
      AMF_VIDEO_ENCODER_HEVC_QUERY_TIMEOUT, AMF_VIDEO_ENCODER_HEVC_FORCE_PICTURE_TYPE, AMF_VIDEO_ENCODER_HEVC_INSERT_HEADER,
      nullptr, AMF_VIDEO_ENCODER_HEVC_TARGET_BITRATE, AMF_VIDEO_ENCODER_HEVC_PEAK_BITRATE,
      AMF_VIDEO_ENCODER_HEVC_VBV_BUFFER_SIZE, AMF_VIDEO_ENCODER_HEVC_USAGE_ULTRA_LOW_LATENCY,
      AMF_VIDEO_ENCODER_HEVC_QUALITY_PRESET_SPEED, AMF_VIDEO_ENCODER_HEVC_RATE_CONTROL_METHOD_CBR,
      AMF_VIDEO_ENCODER_HEVC_OUTPUT_MODE_FRAME, AMF_VIDEO_ENCODER_HEVC_PICTURE_TYPE_IDR};
  return hevc ? h265 : h264;
}

inline amf_int64 ReadAmf(amf::AMFComponent* encoder, const wchar_t* key) {
  amf_int64 value = -1;
  return encoder->GetProperty(key, &value) == AMF_OK ? value : -1;
}

inline bool CheckAmfPreset(amf::AMFComponent* e, const AmfCodec& p) {
  return ReadAmf(e, p.usage) == p.ull && ReadAmf(e, p.quality) == p.speed && ReadAmf(e, p.control) == p.cbr;
}

bool CheckH264Amf(amf::AMFComponent* encoder, int fps, int bitrate, bool via_ffmpeg);
void LogH264AmfRate(amf::AMFComponent* encoder, bool via_ffmpeg, int bitrate, bool ok);

// Target and peak of a running encoder, without a new session or keyframe.
// The peak never drops below the target on the way.
struct AmfRate {
  int target = 0;
  int peak = 0;

  bool Set(amf::AMFComponent* encoder, const AmfCodec& properties, int rate) {
    auto set = [encoder, rate](const wchar_t* key, int& old) {
      if (old == rate && ReadAmf(encoder, key) == rate) return true;
      amf_int64 read = -1;
      if (encoder->SetProperty(key, static_cast<amf_int64>(rate)) != AMF_OK ||
          encoder->GetProperty(key, &read) != AMF_OK || read != rate) {
        old = static_cast<int>(ReadAmf(encoder, key));
        return false;
      }
      old = rate;
      return true;
    };
    const bool increase = rate > peak;
    auto& first = increase ? peak : target;
    auto& second = increase ? target : peak;
    const auto* first_key = increase ? properties.peak : properties.target;
    const auto* second_key = increase ? properties.target : properties.peak;
    const int previous = first;
    if (!set(first_key, first)) return false;
    if (set(second_key, second)) return true;
    if (encoder->SetProperty(first_key, static_cast<amf_int64>(previous)) == AMF_OK) first = previous;
    return false;
  }
};

}  // namespace openremote_native::media_internal
