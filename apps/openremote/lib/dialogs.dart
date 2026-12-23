// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';

import 'pages/login.dart';

export 'dialogs/app_popovers.dart';
export 'dialogs/device_info_dialog.dart';
export 'dialogs/settings_dialog.dart';
export 'dialogs/update_about_dialogs.dart';

/// Sign-in: full-screen page on phones, dialog on desktop. See
/// `pages/login.dart`.
Future<void> showLoginDialog(BuildContext context) => openLogin(context);
