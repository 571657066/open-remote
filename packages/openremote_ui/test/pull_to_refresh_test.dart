// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform short pull, threshold, hold and release', (
      tester,
    ) async {
      final done = Completer<void>();
      var refreshes = 0;
      var haptics = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(brightness: Brightness.light)
              .copyWith(platform: platform),
          home: Scaffold(
            body: ORHomePage(
              title: 'Title',
              child: ORPullToRefresh(
                onRefresh: () {
                  refreshes++;
                  return done.future;
                },
                child: ListView(children: const [Text('Row')]),
              ),
            ),
          ),
        ),
      );
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      final header = y('Title');
      final row = y('Row');
      final ring = find.byType(ORLoading);
      await tester.drag(find.byType(ListView), const Offset(0, 65));
      await tester.pumpAndSettle();
      expect(refreshes, 0);
      expect(haptics, 0);
      final finger = await tester.startGesture(const Offset(120, 160));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 10));
      await tester.pump();
      expect(y('Row'), greaterThan(row));
      expect(ring, findsNothing);
      await finger.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(tester.widget<ORLoading>(ring).value, inExclusiveRange(0, 1));
      await finger.moveBy(const Offset(0, 120));
      await finger.moveBy(const Offset(0, 20));
      await tester.pump();
      expect(haptics, 1);
      expect(y('Title'), header);
      expect(refreshes, 0);
      final peak = y('Row');
      await finger.moveBy(const Offset(0, -35));
      await tester.pump();
      expect(y('Row'), inExclusiveRange(row + 76, peak));
      expect(haptics, 1);
      await finger.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(refreshes, 1);
      expect(y('Row'), row + 64);
      expect(tester.getCenter(ring).dy, y('Row') - 32);
      final rotation = tester.widget<RotationTransition>(
        find
            .descendant(of: ring, matching: find.byType(RotationTransition))
            .first,
      );
      final angle = rotation.turns.value;
      await tester.pump(const Duration(milliseconds: 180));
      expect(rotation.turns.value, isNot(angle));
      expect(y('Row'), row + 64);
      done.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 65));
      final scale = tester.widget<ScaleTransition>(
        find.ancestor(of: ring, matching: find.byType(ScaleTransition)).first,
      );
      expect(scale.scale.value, inExclusiveRange(0, 1));
      expect(y('Row'), row + 64);
      await tester.pumpAndSettle();
      expect(ring, findsNothing);
      expect(y('Row'), row);
    });
  }
}
