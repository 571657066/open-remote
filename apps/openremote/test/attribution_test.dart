// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
    // LicensePage shows an animated spinner while the SDK loads its notices.
    // Exercise navigation here. The asset test verifies the individual entries.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LicensePage), findsOneWidget);
    expect(
      tester.widget<LicensePage>(find.byType(LicensePage)).applicationLegalese,
      contains('Uses HarmonyOS Sans fonts'),
    );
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
  });
}
