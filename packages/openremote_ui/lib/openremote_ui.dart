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
