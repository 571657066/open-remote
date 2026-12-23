// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// Flutter MethodChannel bridge ("openremote_native/linux_microphone") for Linux
// controller microphone enumeration and capture.
#pragma once

#include <flutter_linux/flutter_linux.h>

void AttachLinuxMicrophone(FlBinaryMessenger* messenger);
