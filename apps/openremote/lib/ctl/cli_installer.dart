// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

/// Optional desktop PATH installation for the bundled `open-remote` CLI.
library;

export 'cli_installer_stub.dart' if (dart.library.io) 'cli_installer_io.dart';
