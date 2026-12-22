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

#ifndef OPENREMOTE_NATIVE_CAPTURE_BACKEND_POLICY_H_
#define OPENREMOTE_NATIVE_CAPTURE_BACKEND_POLICY_H_

#include <string_view>

namespace openremote_native {

struct CaptureBackendPlan {
  bool try_dxgi_first = true;
  bool allow_wgc_fallback = false;
  bool fail_on_display_lost = false;
  int startup_retry_ms = 500;
};

// Decides Windows screen capture order:
// - SYSTEM desktop helper (FollowsInputDesktop) cannot use WGC on Winlogon and
//   stays DXGI -> GDI.
// - Wireless extended displays and multiscreen lanes (prefer_dxgi /
//   require_extended_display) stay DXGI-only and fail fast if the display drops.
// - User-mode physical displays try DXGI GPU first (adapter-matched device,
//   0.15 ms capture latency, monotonic timestamps, 1:1 present pacing) and fall
//   back automatically to WGC GPU when DXGI is unavailable (hybrid-GPU
//   DXGI_ERROR_UNSUPPORTED, rotated outputs, HDR-to-SDR format mismatch, or
//   exhausted Desktop Duplication slots).
inline CaptureBackendPlan ChooseCaptureBackend(bool prefer_dxgi, bool follows_input_desktop,
                                               bool require_extended_display, bool managed_virtual = false) {
  CaptureBackendPlan plan;
  const bool strict_dxgi = prefer_dxgi || follows_input_desktop || require_extended_display;
  plan.try_dxgi_first = true;
  plan.allow_wgc_fallback = !strict_dxgi;
  plan.fail_on_display_lost = prefer_dxgi || require_extended_display;
  plan.startup_retry_ms = managed_virtual && !strict_dxgi ? 750 : (strict_dxgi ? 500 : 120);
  return plan;
}

// Returns true when a DXGI startup/runtime error is non-transient and should
// skip further DXGI retry slices (allowing immediate WGC fallback when enabled).
inline bool IsPermanentDxgiError(std::string_view error, bool allow_wgc_fallback) {
  if (error == "rotated") return true;
  if (!allow_wgc_fallback || error.empty()) return false;
  // DXGI_ERROR_UNSUPPORTED (0x887a0004): hybrid-GPU / unsupported desktop mode.
  if (error.find("0x887a0004") != std::string_view::npos) return true;
  // DXGI_ERROR_NOT_CURRENTLY_AVAILABLE (0x887a0022): all 4 DD slots occupied.
  if (error.find("0x887a0022") != std::string_view::npos) return true;
  // E_ACCESSDENIED (0x80070005): protected/inaccessible desktop in user mode.
  if (error.find("0x80070005") != std::string_view::npos) return true;
  // Format/size mismatch (e.g., HDR desktop when SDR BGRA8 was requested).
  if (error.rfind("mode ", 0) == 0) return true;
  // Indirect/virtual output not exposed via DXGI EnumOutputs.
  if (error == "no primary output") return true;
  return false;
}

// Guards waiting for an async MFT encoder to emit its in-flight picture before
// calling IDXGIOutputDuplication::AcquireNextFrame on the shared D3D11 device.
// Without this wait, AcquireNextFrame(33 ms) holds the D3D11 multithread lock
// and stalls AMD H.264 MFT output from ~7 ms to 17-44 ms. If an unfamiliar
// driver (e.g., an MFT with 1-frame internal lookahead) repeatedly times out
// without draining to zero, the guard disables waiting automatically.
class AsyncOutputWaitGuard {
 public:
  bool ShouldWait() const { return !disabled_; }

  void RecordResult(bool drained) {
    if (drained) {
      consecutive_timeouts_ = 0;
      return;
    }
    if (++consecutive_timeouts_ >= kMaxConsecutiveTimeouts) {
      disabled_ = true;
    }
  }

  void Reset() {
    consecutive_timeouts_ = 0;
    disabled_ = false;
  }

 private:
  static constexpr int kMaxConsecutiveTimeouts = 3;
  int consecutive_timeouts_ = 0;
  bool disabled_ = false;
};

}  // namespace openremote_native

#endif  // OPENREMOTE_NATIVE_CAPTURE_BACKEND_POLICY_H_
