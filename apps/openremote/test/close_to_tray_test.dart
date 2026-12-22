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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/windows_general_settings.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('openremote_native');
  final calls = <MethodCall>[];

  void listen(WidgetTester tester) {
    calls.clear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'winPreferences' ? {'launchAtLogin': false} : null;
    });
  }

  final desktops = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux});

  testWidgets('closing keeps the app in the tray unless the user chose to quit', (tester) async {
    listen(tester);
    SharedPreferences.setMockInitialValues({});
    await CloseToTray.sync();
    expect(calls.single.arguments, 'tray');

    calls.clear();
    SharedPreferences.setMockInitialValues({'${defaultTargetPlatform.name}.closeAction': 'quit'});
    await CloseToTray.sync();
    expect(calls.single.arguments, 'quit');
  }, variant: desktops);

  testWidgets('the tray hint is shown once', (tester) async {
    listen(tester);
    SharedPreferences.setMockInitialValues({});
    final s = S.ofSystem;
    await CloseToTray.hint(s);
    await CloseToTray.hint(s);
    expect(calls.where((c) => c.method == 'showTrayHint'), hasLength(1));
  }, variant: desktops);

  testWidgets('settings change what closing does', (tester) async {
    listen(tester);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ORTheme.build(brightness: Brightness.light),
      home: const Scaffold(body: DesktopGeneralSettings()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('最小化到托盘'), findsOneWidget);
    expect(find.byType(ORSwitch), defaultTargetPlatform == TargetPlatform.windows ? findsOneWidget : findsNothing);
    await tester.tap(find.text('最小化到托盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出应用'));
    await tester.pumpAndSettle();
    expect(calls.lastWhere((c) => c.method == 'setCloseAction').arguments, 'quit');
    expect(await CloseToTray.load(), CloseAction.quit);
  }, variant: desktops);
}
