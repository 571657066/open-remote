// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
