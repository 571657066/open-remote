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
