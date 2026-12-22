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

import 'package:material_ui/material_ui.dart';

import 'android_page_transitions.dart';
import 'icons.dart';
import 'metrics.dart';
import 'platform_profile.dart';
import 'tokens.dart';
import 'typography.dart';

/// Builds the app [ThemeData] from the two user choices: brightness and accent.
abstract final class ORTheme {
  static ThemeData build({
    required Brightness brightness,
    ORAccent accent = ORAccent.blue,
  }) {
    AppIcons.ensureTreeShaking();
    final colors = brightness == Brightness.dark
        ? ORColors.dark(accent)
        : ORColors.light(accent);
    final text = ORTextStyles.from(colors);
    final iconTheme = IconThemeData(
      color: colors.textPrimary,
      fill: AppIcons.defaultFill,
      weight: AppIcons.defaultWeight,
      grade: AppIcons.defaultGrade,
      opticalSize: AppIcons.defaultOpticalSize,
    );
    final scheme = ColorScheme.fromSeed(
      seedColor: colors.accent,
      brightness: brightness,
    ).copyWith(
      primary: colors.accent,
      onPrimary: colors.onAccent,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      error: colors.danger,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: ORTextStyles.fontFamily,
      fontFamilyFallback: ORTextStyles.fontFallback,
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.background,
      pageTransitionsTheme: _pageTransitions,
      canvasColor: colors.background,
      dividerColor: colors.divider,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: colors.hover,
      iconTheme: iconTheme,
      primaryIconTheme: iconTheme.copyWith(color: colors.onAccent),
      textTheme: TextTheme(
        bodyMedium: text.body,
        bodyLarge: text.body,
        titleMedium: text.headline,
        labelLarge: text.label,
      ),
      extensions: [colors, text],
    );
  }
}

/// Short accessors so widgets read `context.or.colors.accent`.
extension ORContext on BuildContext {
  ORThemeAccess get or => ORThemeAccess(this);
}

class ORThemeAccess {
  const ORThemeAccess(this._context);
  final BuildContext _context;

  ORColors get colors => Theme.of(_context).extension<ORColors>()!;
  ORTextStyles get text => Theme.of(_context).extension<ORTextStyles>()!;
  ORMetrics get metrics => ORMetrics.of(_context);
  ORPlatformProfile get platform => ORPlatformScope.of(_context);
}

/// User-facing appearance settings. Persist it however the app likes; the
/// design system only needs these three values.
class ORAppearance extends ChangeNotifier {
  ORAppearance({
    this._themeMode = ThemeMode.system,
    this._accent = ORAccent.blue,
    this._locale,
  });

  ThemeMode _themeMode;
  ORAccent _accent;
  Locale? _locale;

  ThemeMode get themeMode => _themeMode;
  ORAccent get accent => _accent;

  /// `null` follows the system language.
  Locale? get locale => _locale;

  set themeMode(ThemeMode v) => _set(() => _themeMode = v, _themeMode != v);
  set accent(ORAccent v) => _set(() => _accent = v, _accent != v);
  set locale(Locale? v) => _set(() => _locale = v, _locale != v);

  void _set(VoidCallback change, bool changed) {
    if (!changed) return;
    change();
    notifyListeners();
  }
}

final _pageTransitions = PageTransitionsTheme(
  builders: {
    ...const PageTransitionsTheme().builders,
    TargetPlatform.android: const AndroidPageTransitions(),
  },
);
