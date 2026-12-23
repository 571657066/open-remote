// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/attribution.dart';
import 'package:openremote_app/dialogs/update_about_dialogs.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets(
    'bundled license texts include both original work and third parties',
    (tester) async {
      final texts = <String, String>{};
      final entries = await tester.runAsync(() => bundledLicenses().toList());
      for (final license in entries!) {
        texts[license.packages.single] = license.paragraphs
            .map((p) => p.text)
            .join(' ');
      }
      expect(texts['OpenRemote'], contains('GNU GENERAL PUBLIC LICENSE'));
      expect(texts['OpenRemote'], contains('Version 3, 29 June 2007'));
      expect(texts['OpenRemote'], contains('GPLv3 section 7(b)'));
      expect(texts['OpenRemote'], contains(attributionCopyright));
      expect(texts['AirHand'], contains('sqlpxc'));
      expect(texts['Snug'], contains('AoyamaShou'));
      expect(texts['openuur'], contains('Jel1ySpot'));
      expect(texts['Go, Pion & MttVDD'], contains('github.com/pion/webrtc'));
      expect(texts['HarmonyOS-Sans'], contains('Huawei Device'));
      expect(texts['JetBrains Mono'], contains('SIL Open Font License'));
      expect(texts['xterm.js'], contains('Christopher Jeffrey'));
      expect(
        texts['FFmpeg (LGPL-2.1-or-later)'],
        contains('GNU LESSER GENERAL PUBLIC LICENSE'),
      );
    },
  );

  testWidgets('Mobile About keeps the font notice on the license page', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        home: const AboutPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(attributionPhrase), findsOneWidget);
    expect(find.text(attributionCopyright), findsOneWidget);
    expect(find.text(sourceUrl), findsOneWidget);
    expect(find.text('GPL-3.0-only'), findsOneWidget);
    expect(find.textContaining('HarmonyOS Sans'), findsNothing);
    await tester.ensureVisible(find.text('Licenses and credits'));
    await tester.tap(find.text('Licenses and credits'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ORTopBar), findsOneWidget);
    expect(find.byType(LicensePage), findsNothing);
    expect(find.text('Licenses and credits'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Desktop About keeps the license button without a font footer', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        home: const Scaffold(body: AboutContent()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('HarmonyOS Sans'), findsNothing);
    expect(find.text(attributionPhrase), findsOneWidget);
    expect(
      find.widgetWithText(ORButton, 'Licenses and credits'),
      findsOneWidget,
    );
    await tester.tap(find.text('Licenses and credits'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(ORDialog), findsOneWidget);
    expect(find.byType(LicensePage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('License search and navigation on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final desktop =
          platform == TargetPlatform.macOS ||
          platform == TargetPlatform.windows;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop
          ? const Size(844, 574)
          : const Size(360, 760);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.reset();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(
            brightness: desktop ? Brightness.dark : Brightness.light,
          ),
          home: Scaffold(
            body: LicenseBrowser(
              desktop: desktop,
              catalog: const {
                'Example': ['First notice', 'Second notice'],
                'OpenRemote': ['Project license'],
              },
            ),
          ),
        ),
      );
      expect(find.text('Uses HarmonyOS Sans fonts'), findsOneWidget);
      if (desktop) expect(find.text('Project license'), findsOneWidget);
      await tester.enterText(find.byType(ORTextField), 'missing');
      await tester.pumpAndSettle();
      expect(find.text('No matching components'), findsOneWidget);
      await tester.enterText(find.byType(ORTextField), 'exAMp');
      await tester.pumpAndSettle();
      if (!desktop) {
        await tester.tap(find.text('Example'));
        await tester.pumpAndSettle();
        expect(find.byType(ORTopBar), findsOneWidget);
      }
      expect(find.text('First notice'), findsOneWidget);
      expect(find.text('Second notice'), findsOneWidget);
      if (!desktop) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('exAMp'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
