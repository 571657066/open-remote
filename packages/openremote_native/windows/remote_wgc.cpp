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

#include "remote_wgc.h"

#include <d3d11_4.h>
#include <dxgi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <winrt/Windows.Graphics.DirectX.h>
#include <wrl/client.h>

#include <cstdio>

namespace openremote_native {

namespace wgc = winrt::Windows::Graphics::Capture;
namespace d3d = winrt::Windows::Graphics::DirectX::Direct3D11;
using Microsoft::WRL::ComPtr;

namespace {

std::string Describe(const char* stage, HRESULT hr) {
  char text[128];
  std::snprintf(text, sizeof(text), "WGC %s (0x%08lx)", stage, static_cast<unsigned long>(hr));
  return text;
}

}  // namespace

struct WgcCapture::Impl {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  ComPtr<ID3D11Texture2D> staging;
  d3d::IDirect3DDevice rt_device{nullptr};
  wgc::GraphicsCaptureItem item{nullptr};
  wgc::Direct3D11CaptureFramePool pool{nullptr};
  wgc::GraphicsCaptureSession session{nullptr};
  winrt::Windows::Graphics::SizeInt32 size{};
  bool closed = false;
  winrt::event_token closed_token{};
  winrt::event_token arrived_token{};
  bool cursor = true;

  ~Impl() {
    try {
      if (pool) pool.FrameArrived(arrived_token);
      if (item) item.Closed(closed_token);
      if (session) session.Close();
      if (pool) pool.Close();
    } catch (...) {
    }
  }
};

WgcCapture::WgcCapture() : event_(::CreateEventW(nullptr, FALSE, FALSE, nullptr)) {
  LARGE_INTEGER frequency{};
  if (::QueryPerformanceFrequency(&frequency)) qpc_frequency_ = frequency.QuadPart;
}

WgcCapture::~WgcCapture() {
  impl_.reset();
  if (event_) ::CloseHandle(event_);
}

bool WgcCapture::Start(HMONITOR monitor, bool cursor) {
  impl_.reset();
  timing_.Reset();
  auto impl = std::make_unique<Impl>();
  try {
    if (!wgc::GraphicsCaptureSession::IsSupported()) {
      error_ = "WGC unsupported";
      return false;
    }
    HRESULT hr = ::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                     nullptr, 0, D3D11_SDK_VERSION, &impl->device, nullptr, &impl->context);
    if (FAILED(hr)) {
      error_ = Describe("device", hr);
      return false;
    }
    // The encoder uses this device from its own thread too.
    ComPtr<ID3D11Multithread> multithread;
    if (SUCCEEDED(impl->context.As(&multithread))) multithread->SetMultithreadProtected(TRUE);
    ComPtr<IDXGIDevice> dxgi;
    impl->device.As(&dxgi);
    winrt::com_ptr<::IInspectable> inspectable;
    hr = ::CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(), inspectable.put());
    if (FAILED(hr)) {
      error_ = Describe("winrt device", hr);
      return false;
    }
    impl->rt_device = inspectable.as<d3d::IDirect3DDevice>();
    auto interop = winrt::get_activation_factory<wgc::GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    hr = interop->CreateForMonitor(monitor, winrt::guid_of<wgc::GraphicsCaptureItem>(), winrt::put_abi(impl->item));
    if (FAILED(hr) || !impl->item) {
      error_ = Describe("item", hr);
      return false;
    }
    impl->size = impl->item.Size();
    if (impl->size.Width <= 0 || impl->size.Height <= 0) {
      error_ = "WGC empty monitor";
      return false;
    }
    impl->pool = wgc::Direct3D11CaptureFramePool::CreateFreeThreaded(
        impl->rt_device, winrt::Windows::Graphics::DirectX::DirectXPixelFormat::B8G8R8A8UIntNormalized, 3,
        impl->size);
    impl->session = impl->pool.CreateCaptureSession(impl->item);
    Impl* raw = impl.get();
    impl->closed_token = impl->item.Closed([raw](auto&&, auto&&) { raw->closed = true; });
    HANDLE event = event_;
    impl->arrived_token = impl->pool.FrameArrived([event](auto&&, auto&&) {
      if (event) ::SetEvent(event);
    });
    // Newer Windows only: no yellow border, cursor on demand.
    try {
      impl->session.IsBorderRequired(false);
    } catch (...) {
    }
    try {
      impl->session.IsCursorCaptureEnabled(cursor);
    } catch (...) {
    }
    // Windows 11 24H2+ (IGraphicsCaptureSession5): default MinUpdateInterval is
    // 16 ms (~60 Hz). Setting 0 enables high-refresh capture. Check property
    // availability first for compatibility with older versions of Windows.
    try {
      if (winrt::Windows::Foundation::Metadata::ApiInformation::IsPropertyPresent(
              L"Windows.Graphics.Capture.GraphicsCaptureSession", L"MinUpdateInterval")) {
        impl->session.MinUpdateInterval(winrt::Windows::Foundation::TimeSpan{0});
      }
    } catch (...) {
    }
    impl->cursor = cursor;
    impl->session.StartCapture();
  } catch (const winrt::hresult_error& e) {
    error_ = Describe("start", e.code());
    return false;
  } catch (...) {
    error_ = "WGC start failed";
    return false;
  }
  impl_ = std::move(impl);
  return true;
}

bool WgcCapture::StartWindow(HWND hwnd, bool cursor) {
  impl_.reset();
  timing_.Reset();
  if (!hwnd || !::IsWindow(hwnd) || ::IsIconic(hwnd)) {
    error_ = "WGC invalid or minimized window";
    return false;
  }
  auto impl = std::make_unique<Impl>();
  try {
    if (!wgc::GraphicsCaptureSession::IsSupported()) {
      error_ = "WGC unsupported";
      return false;
    }
    HRESULT hr = ::D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                     nullptr, 0, D3D11_SDK_VERSION, &impl->device, nullptr, &impl->context);
    if (FAILED(hr)) {
      error_ = Describe("device", hr);
      return false;
    }
    ComPtr<ID3D11Multithread> multithread;
    if (SUCCEEDED(impl->context.As(&multithread))) multithread->SetMultithreadProtected(TRUE);
    ComPtr<IDXGIDevice> dxgi;
    impl->device.As(&dxgi);
    winrt::com_ptr<::IInspectable> inspectable;
    hr = ::CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(), inspectable.put());
    if (FAILED(hr)) {
      error_ = Describe("winrt device", hr);
      return false;
    }
    impl->rt_device = inspectable.as<d3d::IDirect3DDevice>();
    auto interop = winrt::get_activation_factory<wgc::GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    hr = interop->CreateForWindow(hwnd, winrt::guid_of<wgc::GraphicsCaptureItem>(), winrt::put_abi(impl->item));
    if (FAILED(hr) || !impl->item) {
      error_ = Describe("window item", hr);
      return false;
    }
    impl->size = impl->item.Size();
    if (impl->size.Width <= 0 || impl->size.Height <= 0) {
      error_ = "WGC empty window";
      return false;
    }
    impl->pool = wgc::Direct3D11CaptureFramePool::CreateFreeThreaded(
        impl->rt_device, winrt::Windows::Graphics::DirectX::DirectXPixelFormat::B8G8R8A8UIntNormalized, 3,
        impl->size);
    impl->session = impl->pool.CreateCaptureSession(impl->item);
    Impl* raw = impl.get();
    impl->closed_token = impl->item.Closed([raw](auto&&, auto&&) { raw->closed = true; });
    HANDLE event = event_;
    impl->arrived_token = impl->pool.FrameArrived([event](auto&&, auto&&) {
      if (event) ::SetEvent(event);
    });
    try {
      impl->session.IsBorderRequired(false);
    } catch (...) {
    }
    try {
      impl->session.IsCursorCaptureEnabled(cursor);
    } catch (...) {
    }
    try {
      if (winrt::Windows::Foundation::Metadata::ApiInformation::IsPropertyPresent(
              L"Windows.Graphics.Capture.GraphicsCaptureSession", L"MinUpdateInterval")) {
        impl->session.MinUpdateInterval(winrt::Windows::Foundation::TimeSpan{0});
      }
    } catch (...) {
    }
    impl->cursor = cursor;
    impl->session.StartCapture();
  } catch (const winrt::hresult_error& e) {
    error_ = Describe("window start", e.code());
    return false;
  } catch (...) {
    error_ = "WGC window start failed";
    return false;
  }
  impl_ = std::move(impl);
  return true;
}

void WgcCapture::SetCursor(bool cursor) {
  if (!impl_ || impl_->cursor == cursor) return;
  impl_->cursor = cursor;
  try {
    impl_->session.IsCursorCaptureEnabled(cursor);
  } catch (...) {
  }
}

ID3D11Device* WgcCapture::device() const { return impl_ ? impl_->device.Get() : nullptr; }

// [relative]: the frame's composition time in 100 ns QPC units.
void WgcCapture::NoteDelay(int64_t relative, int64_t received) {
  if (const auto units = CaptureTiming::QpcTo100ns(received, qpc_frequency_)) {
    timing_.Add(relative, *units, 10000000);
  }
}

std::optional<double> WgcCapture::TakeDelayAverage() {
  LARGE_INTEGER now{};
  if (!::QueryPerformanceCounter(&now)) return std::nullopt;
  const auto units = CaptureTiming::QpcTo100ns(now.QuadPart, qpc_frequency_);
  if (!units) return std::nullopt;
  return timing_.TakeAverage(*units, 10000000);
}

bool WgcCapture::ReadTexture(const TextureSink& sink, bool* lost) {
  *lost = false;
  if (!impl_ || impl_->closed) {
    *lost = true;
    return false;
  }
  try {
    // Newest frame only: older ones queued in the pool are stale.
    auto frame = impl_->pool.TryGetNextFrame();
    if (!frame) return false;
    while (auto newer = impl_->pool.TryGetNextFrame()) {
      frame.Close();
      frame = newer;
    }
    LARGE_INTEGER received{};
    const bool timed = ::QueryPerformanceCounter(&received);
    const int64_t relative = frame.SystemRelativeTime().count();
    const auto content = frame.ContentSize();
    if (content.Width <= 0 || content.Height <= 0) return false;
    if (content.Width != impl_->size.Width || content.Height != impl_->size.Height) {
      // The screen changed size: new buffers, and the next frame has it.
      impl_->size = content;
      impl_->pool.Recreate(impl_->rt_device,
                           winrt::Windows::Graphics::DirectX::DirectXPixelFormat::B8G8R8A8UIntNormalized, 3, content);
      impl_->staging.Reset();
      timing_.Reset();
      return false;
    }
    auto access = frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
    ComPtr<ID3D11Texture2D> texture;
    if (FAILED(access->GetInterface(IID_PPV_ARGS(&texture)))) return false;
    D3D11_TEXTURE2D_DESC desc{};
    texture->GetDesc(&desc);
    frame_time_ = relative;
    sink(texture.Get(), (std::min)(static_cast<int>(desc.Width), static_cast<int>(content.Width)),
         (std::min)(static_cast<int>(desc.Height), static_cast<int>(content.Height)));
    if (timed) NoteDelay(relative, received.QuadPart);
    return true;
  } catch (const winrt::hresult_error& e) {
    error_ = Describe("frame", e.code());
    *lost = true;
    return false;
  } catch (...) {
    *lost = true;
    return false;
  }
}

bool WgcCapture::Read(const Sink& sink, bool* lost) {
  bool mapped_ok = false;
  if (!ReadTexture([&](ID3D11Texture2D* texture, int width, int height) {
        D3D11_TEXTURE2D_DESC desc{};
        texture->GetDesc(&desc);
        if (impl_->staging) {
          D3D11_TEXTURE2D_DESC have{};
          impl_->staging->GetDesc(&have);
          if (have.Width != desc.Width || have.Height != desc.Height) impl_->staging.Reset();
        }
        if (!impl_->staging) {
          D3D11_TEXTURE2D_DESC staging = desc;
          staging.Usage = D3D11_USAGE_STAGING;
          staging.BindFlags = 0;
          staging.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
          staging.MiscFlags = 0;
          staging.MipLevels = 1;
          staging.ArraySize = 1;
          if (FAILED(impl_->device->CreateTexture2D(&staging, nullptr, &impl_->staging))) return;
        }
        impl_->context->CopyResource(impl_->staging.Get(), texture);
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (FAILED(impl_->context->Map(impl_->staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) return;
        sink(static_cast<const uint8_t*>(mapped.pData), mapped.RowPitch, width, height);
        impl_->context->Unmap(impl_->staging.Get(), 0);
        mapped_ok = true;
      }, lost)) {
    return false;
  }
  return mapped_ok;
}

}  // namespace openremote_native
