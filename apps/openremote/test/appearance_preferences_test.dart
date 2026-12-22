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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/appearance_preferences.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ORAppearance> restart([String url = '']) async {
    await (await SharedPreferences.getInstance()).reload();
    return loadAppearance(uri: Uri.parse(url));
  }

  test(
    'theme, accent and language survive restart including system settings',
    () async {
      var appearance = await restart();
      expect(appearance.themeMode, ThemeMode.system);
      expect(appearance.accent, ORAccent.blue);
      expect(appearance.locale, const Locale('zh'));
      for (final (mode, accent, locale) in [
        (ThemeMode.dark, ORAccent.orange, const Locale('en')),
        (ThemeMode.light, ORAccent.indigo, const Locale('zh')),
        (ThemeMode.system, ORAccent.green, null),
      ]) {
        appearance
          ..themeMode = mode
          ..accent = accent
          ..locale = locale
          ..dispose();
        appearance = await restart();
        expect(appearance.themeMode, mode);
        expect(appearance.accent, accent);
        expect(appearance.locale, locale);
      }
      appearance.dispose();
    },
  );

  test(
    'URL overrides never leak into saved preferences when accent changes',
    () async {
      final original = await restart();
      original
        ..themeMode = ThemeMode.light
        ..locale = const Locale('en')
        ..dispose();
      final preview = await restart('?theme=dark&lang=zh');
      expect(preview.themeMode, ThemeMode.dark);
      expect(preview.locale, const Locale('zh'));
      preview
        ..accent = ORAccent.teal
        ..dispose();
      final next = await restart();
      expect(next.themeMode, ThemeMode.light);
      expect(next.locale, const Locale('en'));
      expect(next.accent, ORAccent.teal);
      next.dispose();
    },
  );

  test('invalid stored values fall back independently', () async {
    SharedPreferences.setMockInitialValues({
      'appearance.themeMode': 42,
      'appearance.accent': 'purple',
      'appearance.language': 'unknown',
    });
    final appearance = await restart('?theme=nope&lang=unknown');
    expect(appearance.themeMode, ThemeMode.system);
    expect(appearance.accent, ORAccent.purple);
    expect(appearance.locale, const Locale('zh'));
    appearance.dispose();
  });

  testWidgets('the very first MaterialApp frame uses the restored appearance', (
    tester,
  ) async {
    final previousDemo = AppState.demoMode;
    AppState.demoMode = true;
    addTearDown(() => AppState.demoMode = previousDemo);
    final previous = await restart();
    previous
      ..themeMode = ThemeMode.dark
      ..accent = ORAccent.pink
      ..locale = const Locale('en')
      ..dispose();
    await tester.pumpWidget(OpenRemoteApp(initialAppearance: await restart()));
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(app.locale, const Locale('en'));
    expect(
      app.darkTheme!.colorScheme.primary,
      ORTheme.build(
        brightness: Brightness.dark,
        accent: ORAccent.pink,
      ).colorScheme.primary,
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
