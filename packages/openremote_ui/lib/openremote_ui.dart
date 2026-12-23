// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

/// OpenRemote design system.
///
/// Layers:
/// * foundation — tokens (colour roles, spacing, radius, motion), type scale,
///   size metrics per form factor, theme builder and platform material policy.
/// * components — widgets built only from foundation values. Components take
///   all user-visible text as parameters; they never hard-code strings.
library;

export 'src/foundation/icons.dart';
export 'src/foundation/metrics.dart';
export 'src/foundation/platform_profile.dart';
export 'src/foundation/theme.dart';
export 'src/foundation/tokens.dart';
export 'src/foundation/typography.dart';

export 'src/components/auth.dart';
export 'src/components/badges.dart';
export 'src/components/buttons.dart';
export 'src/components/controls.dart';
export 'src/components/device.dart';
export 'src/components/display.dart';
export 'src/components/lists.dart';
export 'src/components/menu.dart';
export 'src/components/glass_bar_button.dart';
export 'src/components/navigation.dart';
export 'src/components/pull_to_refresh.dart';
export 'src/components/loading.dart';
export 'src/components/native_blur.dart';
export 'src/components/overlays.dart';
export 'src/components/pressable.dart';
export 'src/components/remote_icon.dart';
export 'src/components/remote_input.dart';
export 'src/components/virtual_controls.dart';
export 'src/components/session.dart';
export 'src/components/surfaces.dart';
export 'src/components/text_shortcuts.dart';
export 'src/components/wallpaper.dart';
export 'src/components/shortcut_bar.dart';
