// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  test('forOS maps versions to hosts', () {
    expect(ORPlatformProfile.forOS('macos', 26).host, ORHost.macos26);
    expect(ORPlatformProfile.forOS('macos', 15).host, ORHost.macos15);
    expect(ORPlatformProfile.forOS('ios', 26).host, ORHost.ios26);
    expect(ORPlatformProfile.forOS('windows', 11).sidebar, ORMaterialEffect.mica);
  });

  test('native backdrop reserves the macOS title bar only', () {
    expect(ORPlatformProfile.forHost(ORHost.macos26).withNativeBackdrop(true).titleBarInset, 28);
    expect(ORPlatformProfile.forHost(ORHost.windows11).withNativeBackdrop(true).titleBarInset, 0);
    expect(ORPlatformProfile.forHost(ORHost.macos26).withNativeBackdrop(false).titleBarInset, 0);
  });

  testWidgets('glass skips the Flutter blur when the host draws the material', (tester) async {
    Future<void> pump(ORPlatformProfile p) => tester.pumpWidget(MaterialApp(
          theme: ORTheme.build(brightness: Brightness.light),
          home: ORPlatformScope(profile: p, child: const ORGlass(child: SizedBox(width: 100, height: 40))),
        ));
    final mica = ORPlatformProfile.forHost(ORHost.windows11);
    await pump(mica);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await pump(mica.withNativeBackdrop(true));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('on-accent button keeps dark text in dark mode', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.dark),
      home: const Center(child: OROnAccentButton(label: '断开所有远控')),
    ));
    final text = tester.widget<Text>(find.text('断开所有远控'));
    expect(text.style?.color, OROnAccentButton.foreground);
  });

  testWidgets('caption buttons call the window hooks', (tester) async {
    final calls = <String>[];
    ORWindowChrome.minimize = () => calls.add('min');
    ORWindowChrome.close = () => calls.add('close');
    addTearDown(() => ORWindowChrome.minimize = ORWindowChrome.close = null);
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.light),
      home: const Scaffold(body: ORWindowTitleBar(title: Text('OpenRemote'))),
    ));
    await tester.tap(find.byIcon(AppIcons.windowMinimize));
    await tester.tap(find.byIcon(AppIcons.close));
    expect(calls, ['min', 'close']);
    expect(find.text('OpenRemote'), findsOneWidget);
  });
}
