// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/session_protocol.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('downshift notice is brief and passes taps through', (tester) async {
    late BuildContext viewer;
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.light),
      home: Builder(builder: (context) {
        viewer = context;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: const SizedBox.expand(),
        );
      }),
    ));
    const event = {'height': 720, 'fps': 30};
    showAdaptationNotice(viewer, event);
    await tester.pump();
    expect(find.textContaining('720p'), findsNothing);
    showAdaptationNotice(viewer, {...event, 'adaptationNotice': true});
    await tester.pump();
    final label = find.textContaining('720p');
    expect(label, findsOneWidget);
    await tester.tapAt(tester.getCenter(label));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(label, findsNothing);
  });
}
