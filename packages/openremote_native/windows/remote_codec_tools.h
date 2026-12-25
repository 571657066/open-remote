// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.

#pragma once

#include <flutter/encodable_value.h>

namespace openremote_native {

// Probes GPU hardware encode/decode capabilities. Runs Media Foundation and
// encoder/decoder initializations, so call it on a worker thread.
flutter::EncodableMap ProbeVideoCodecs();

// Downloads Microsoft's official free HEVC Video Extensions package from the
// Microsoft Store CDN mirror listing, verifies the Microsoft Authenticode
// signature, installs it per user, and returns a fresh ProbeVideoCodecs() map
// plus installOk / exitCode / detail fields. Runs on a worker thread.
flutter::EncodableMap InstallHevcDecoder(bool reinstall = false);

}  // namespace openremote_native
