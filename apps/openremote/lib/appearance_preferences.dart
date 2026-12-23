// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _themeKey = 'appearance.themeMode';
const _accentKey = 'appearance.accent';
const _languageKey = 'appearance.language';

/// Called before the main window's first frame. Session windows receive the
/// effective appearance from their parent and never persist it themselves.
Future<ORAppearance> loadAppearance({Uri? uri}) async {
  SharedPreferences? store;
  try {
    store = await SharedPreferences.getInstance();
  } catch (_) {
    // An unavailable preferences store must not block startup.
  }

  final query = (uri ?? Uri.base).queryParameters;
  ThemeMode? theme(Object? value) =>
      ThemeMode.values.where((mode) => mode.name == value).firstOrNull;
  String? language(Object? value) => switch (value) {
    'zh' => 'zh',
    'en' => 'en',
    'system' => 'system',
    _ => null,
  };

  final themeOverride = theme(query['theme']);
  final languageOverride = language(query['lang']);
  var mode = themeOverride ?? theme(store?.get(_themeKey)) ?? ThemeMode.system;
  var lang = languageOverride ?? language(store?.get(_languageKey)) ?? 'zh';
  final savedAccent = store?.get(_accentKey);
  var accent =
      ORAccent.values.where((a) => a.name == savedAccent).firstOrNull ??
      ORAccent.blue;
  final appearance = ORAppearance(
    themeMode: mode,
    accent: accent,
    locale: lang == 'system' ? null : Locale(lang),
  );

  // Persist only the edited field. Test URL overrides are scoped to this run.
  if (store case final prefs?) {
    appearance.addListener(() {
      if (themeOverride == null && mode != appearance.themeMode) {
        mode = appearance.themeMode;
        prefs.setString(_themeKey, mode.name).ignore();
      }
      if (accent != appearance.accent) {
        accent = appearance.accent;
        prefs.setString(_accentKey, accent.name).ignore();
      }
      final current = appearance.locale?.languageCode ?? 'system';
      if (languageOverride == null && lang != current) {
        lang = current;
        prefs.setString(_languageKey, lang).ignore();
      }
    });
  }
  return appearance;
}
