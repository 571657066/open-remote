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
      expect(texts['OpenRemote'], contains('EXHIBIT B'));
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
    expect(find.text('CPAL-1.0'), findsOneWidget);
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
