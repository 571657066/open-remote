// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'debug_env_stub.dart' if (dart.library.io) 'debug_env_io.dart' as impl;

bool debugEventsFromEnvironment() => impl.debugEvents();

/// Appends to `<temp>/openremote_events.log` (print output is not visible in
/// release desktop builds).
void appendDebugLog(String line) => impl.appendLog(line);

/// Debug builds: logs raw TCP connects to [targets].
Future<void> probeConnections(List<(String, int)> targets) => impl.probe(targets);

/// OPENREMOTE_NO_NATIVE=1 skips the native window treatment.
bool get skipNativeWindow => impl.skipNative();
