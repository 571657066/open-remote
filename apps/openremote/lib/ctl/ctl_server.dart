// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

/// `open-remote ctl` control server (desktop only; a no-op on the web).
library;

export 'ctl_server_stub.dart' if (dart.library.io) 'ctl_server_io.dart';
export 'ctl_service.dart';
