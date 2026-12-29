// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

#pragma once

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace openremote_native {

// True only for the primary desktop process (not --session-window or
// multi_window helper processes).
bool IsPrimaryAppProcess();

// Starts the OpenRemote system helper service when the app is opened.
// Runs asynchronously on a background thread; never blocks the UI thread.
// If the service is missing, outdated or moved, prompts once via UAC to install
// it (unless the user already cancelled UAC for these exact app files).
void EnsureHostServiceForAppAsync(HWND hwnd);

// Stops the OpenRemote system helper service when the app exits completely.
// Never called for minimize-to-tray. Bounded wait so shutdown cannot hang.
// Safe to call from multiple exit paths; performs the stop at most once.
void StopHostServiceForExit();

}  // namespace openremote_native
