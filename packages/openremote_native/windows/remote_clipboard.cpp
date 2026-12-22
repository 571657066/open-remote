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

#include "remote_clipboard.h"

#include <windows.h>
#include <wincodec.h>
#include <wincrypt.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <cwchar>

#include "remote_channel_internal.h"
#include "remote_json.h"

namespace openremote_native::remote_clipboard {
namespace {
using channel_internal::ClipboardOwner;
using channel_internal::Utf8;
using channel_internal::V;
using channel_internal::Wide;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

constexpr size_t kTextLimit = 128 << 10;

class ClipboardLock {
 public:
  ClipboardLock() : open_(::OpenClipboard(ClipboardOwner()) != FALSE) {}
  ~ClipboardLock() { if (open_) ::CloseClipboard(); }
  explicit operator bool() const { return open_; }
 private:
  bool open_;
};

class GlobalBuffer {
 public:
  explicit GlobalBuffer(HGLOBAL value = nullptr) : value_(value) {}
  ~GlobalBuffer() { if (value_) ::GlobalFree(value_); }
  GlobalBuffer(const GlobalBuffer&) = delete;
  GlobalBuffer& operator=(const GlobalBuffer&) = delete;
  HGLOBAL get() const { return value_; }
  bool Publish(UINT format) {
    if (!value_ || !::SetClipboardData(format, value_)) return false;
    value_ = nullptr;  // The clipboard owns the handle now.
    return true;
  }
 private:
  HGLOBAL value_;
};

class ClipboardCodec {
 public:
  ClipboardCodec() : apartment_(::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)) {
    if (SUCCEEDED(apartment_) || apartment_ == RPC_E_CHANGED_MODE) {
      ::CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
    }
  }
  ~ClipboardCodec() {
    factory.Reset();
    if (SUCCEEDED(apartment_)) ::CoUninitialize();
  }
  ComPtr<IWICImagingFactory> factory;
 private:
  HRESULT apartment_;
};

UINT PngFormat() {
  static const UINT id = ::RegisterClipboardFormatW(L"PNG");
  return id;
}

std::string Base64(const std::string& raw) {
  DWORD count = 0;
  const auto* bytes = reinterpret_cast<const BYTE*>(raw.data());
  const auto flags = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;
  if (!::CryptBinaryToStringA(bytes, static_cast<DWORD>(raw.size()), flags, nullptr, &count)) return {};
  std::string result(count, '\0');
  if (!::CryptBinaryToStringA(bytes, static_cast<DWORD>(raw.size()), flags, result.data(), &count)) return {};
  result.resize(count);
  if (!result.empty() && result.back() == '\0') result.pop_back();
  return result;
}

std::string Unbase64(const std::string& raw) {
  DWORD count = 0;
  if (raw.empty() || raw.size() > kFrameLimit ||
      !::CryptStringToBinaryA(raw.data(), static_cast<DWORD>(raw.size()), CRYPT_STRING_BASE64, nullptr, &count,
                             nullptr, nullptr) || count > kImageLimit) return {};
  std::string result(count, '\0');
  if (!::CryptStringToBinaryA(raw.data(), static_cast<DWORD>(raw.size()), CRYPT_STRING_BASE64,
                             reinterpret_cast<BYTE*>(result.data()), &count, nullptr, nullptr)) return {};
  result.resize(count);
  return result;
}

HGLOBAL CopyGlobal(const void* bytes, size_t count) {
  const auto memory = ::GlobalAlloc(GMEM_MOVEABLE, count);
  if (void* dst = ::GlobalLock(memory)) {
    std::memcpy(dst, bytes, count);
    ::GlobalUnlock(memory);
    return memory;
  }
  if (memory) ::GlobalFree(memory);
  return nullptr;
}

std::string ClipboardText() {
  const auto memory = ::GetClipboardData(CF_UNICODETEXT);
  const auto* text = static_cast<const wchar_t*>(::GlobalLock(memory));
  if (!text) return {};
  const size_t count = (std::min)(::GlobalSize(memory) / sizeof(wchar_t), kTextLimit + 1);
  const auto end = std::wmemchr(text, L'\0', count);
  const std::string result = end ? Utf8(std::wstring(text, end)) : std::string();
  ::GlobalUnlock(memory);
  return result.size() <= kTextLimit ? result : std::string();
}

bool ImageSize(IWICBitmapSource* image, UINT& w, UINT& h) {
  return SUCCEEDED(image->GetSize(&w, &h)) && w > 0 && h > 0 && uint64_t{w} * h <= 40000000;
}

std::string EncodePng(IWICImagingFactory* factory, IWICBitmapSource* bitmap) {
  UINT w, h;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> properties;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  if (!ImageSize(bitmap, w, h) || FAILED(::CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, &properties)) || FAILED(frame->Initialize(properties.Get())) ||
      FAILED(frame->SetSize(w, h)) || FAILED(frame->SetPixelFormat(&format)) ||
      FAILED(frame->WriteSource(bitmap, nullptr)) || FAILED(frame->Commit()) || FAILED(encoder->Commit())) return {};
  STATSTG stat{};
  HGLOBAL handle;
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) || stat.cbSize.QuadPart > kImageLimit ||
      FAILED(::GetHGlobalFromStream(stream.Get(), &handle))) return {};
  const auto* data = static_cast<const char*>(::GlobalLock(handle));
  if (!data) return {};
  std::string result(data, static_cast<size_t>(stat.cbSize.QuadPart));
  ::GlobalUnlock(handle);
  return result;
}

std::string ClipboardPng() {
  if (const auto memory = ::GetClipboardData(PngFormat())) {
    const size_t size = ::GlobalSize(memory);
    if (size == 0 || size > kImageLimit) return {};
    if (const auto* data = static_cast<const char*>(::GlobalLock(memory))) {
      std::string png(data, size);
      ::GlobalUnlock(memory);
      return png;
    }
  }
  // Windows synthesizes CF_BITMAP from DIB/DIBV5 when necessary.
  const auto bitmap = static_cast<HBITMAP>(::GetClipboardData(CF_BITMAP));
  if (!bitmap) return {};
  ClipboardCodec codec;
  ComPtr<IWICBitmap> image;
  if (!codec.factory || FAILED(codec.factory->CreateBitmapFromHBITMAP(bitmap, nullptr, WICBitmapIgnoreAlpha, &image))) {
    return {};
  }
  return EncodePng(codec.factory.Get(), image.Get());
}

HGLOBAL DecodeDib(std::string& png) {
  ClipboardCodec codec;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICFormatConverter> pixels;
  GUID container{};
  UINT w, h;
  if (!codec.factory || FAILED(codec.factory->CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(reinterpret_cast<BYTE*>(png.data()), static_cast<DWORD>(png.size()))) ||
      FAILED(codec.factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) ||
      FAILED(decoder->GetContainerFormat(&container)) || container != GUID_ContainerFormatPng ||
      FAILED(decoder->GetFrame(0, &frame)) || !ImageSize(frame.Get(), w, h) ||
      FAILED(codec.factory->CreateFormatConverter(&pixels)) ||
      FAILED(pixels->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA, WICBitmapDitherTypeNone,
                                nullptr, 0, WICBitmapPaletteTypeCustom))) return nullptr;
  const UINT stride = w * 4;
  const UINT bytes = stride * h;
  const auto memory = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, sizeof(BITMAPV5HEADER) + bytes);
  auto* header = static_cast<BITMAPV5HEADER*>(::GlobalLock(memory));
  if (header) {
    header->bV5Size = sizeof(*header);
    header->bV5Width = w;
    header->bV5Height = -static_cast<LONG>(h);
    header->bV5Planes = 1;
    header->bV5BitCount = 32;
    header->bV5Compression = BI_BITFIELDS;
    header->bV5SizeImage = bytes;
    header->bV5RedMask = 0x00ff0000;
    header->bV5GreenMask = 0x0000ff00;
    header->bV5BlueMask = 0x000000ff;
    header->bV5AlphaMask = 0xff000000;
    header->bV5CSType = LCS_sRGB;
    const HRESULT copied = pixels->CopyPixels(nullptr, stride, bytes, reinterpret_cast<BYTE*>(header + 1));
    ::GlobalUnlock(memory);
    if (SUCCEEDED(copied)) return memory;
  }
  if (memory) ::GlobalFree(memory);
  return nullptr;
}
}  // namespace

std::string Revision() { return std::to_string(::GetClipboardSequenceNumber()); }

std::optional<EncodableMap> Read() {
  ClipboardLock lock;
  if (!lock || ::IsClipboardFormatAvailable(CF_HDROP)) return {};
  auto bytes = ClipboardPng();
  const char* format = "image/png";
  if (bytes.empty()) {
    bytes = ClipboardText();
    format = "text/plain";
  }
  if (bytes.empty()) return {};
  const auto data = Base64(bytes);
  if (data.empty()) return {};
  return EncodableMap{{V("format"), V(format)}, {V("data"), EncodableValue(data)}};
}

std::optional<std::string> Write(const EncodableMap& item) {
  auto bytes = Unbase64(json::Str(item, "data"));
  if (bytes.empty()) return {};
  const auto format = json::Str(item, "format");
  const auto expected = json::Str(item, "expectedRevision");
  if (format == "text/plain") return WriteText(bytes, expected) ? std::optional(Revision()) : std::nullopt;
  if (format != "image/png") return {};
  GlobalBuffer dib(DecodeDib(bytes));
  if (!dib.get()) return {};
  GlobalBuffer png(CopyGlobal(bytes.data(), bytes.size()));
  {
    ClipboardLock lock;
    if (!lock || (!expected.empty() && expected != Revision()) || !::EmptyClipboard()) return {};
    const bool png_set = png.Publish(PngFormat());
    const bool dib_set = dib.Publish(CF_DIBV5);
    if (!png_set && !dib_set) return {};
  }
  return Revision();
}

EncodableMap Reply(const EncodableMap& request) {
  EncodableMap reply{{V("id"), EncodableValue(json::Str(request, "id"))}, {V("action"), V("unavailable")}};
  const auto action = json::Str(request, "action");
  if (action == "read") {
    const auto current = Revision();
    const auto known = json::Str(request, "revision");
    reply[V("revision")] = EncodableValue(current);
    if (known == "baseline" || known == current) {
      reply[V("action")] = V("unchanged");
    } else if (const auto item = Read()) {
      reply.insert(item->begin(), item->end());
      reply[V("action")] = V("data");
    }
  } else if (action == "write") {
    if (const auto current = Write(request)) {
      reply[V("action")] = V("written");
      reply[V("revision")] = EncodableValue(*current);
    }
  }
  return reply;
}

std::string ReadText() {
  ClipboardLock lock;
  return lock ? ClipboardText() : std::string();
}

bool WriteText(const std::string& text, const std::string& expected_revision) {
  if (text.size() > kTextLimit || text.find('\0') != std::string::npos) return false;
  const auto wide = Wide(text);
  if (wide.empty() && !text.empty()) return false;
  GlobalBuffer memory(CopyGlobal(wide.c_str(), (wide.size() + 1) * sizeof(wchar_t)));
  ClipboardLock lock;
  return memory.get() && lock && (expected_revision.empty() || expected_revision == Revision()) &&
         ::EmptyClipboard() && memory.Publish(CF_UNICODETEXT);
}
}  // namespace openremote_native::remote_clipboard
