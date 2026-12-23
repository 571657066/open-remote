// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('shortcut edges follow scroll and resize in $brightness', (
      tester,
    ) async {
      final boundary = GlobalKey();
      var taps = 0;
      Future<void> show(double width) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ORTheme.build(brightness: brightness),
            home: Center(
              child: RepaintBoundary(
                key: boundary,
                child: SizedBox(
                  width: width,
                  child: ORShortcutBar(
                    keys: [
                      GestureDetector(
                        onTap: () => taps++,
                        child: const ColoredBox(
                          color: Color(0xffff0000),
                          child: SizedBox(width: 480, height: 44),
                        ),
                      ),
                    ],
                    actions: [
                      GestureDetector(
                        onTap: () => taps++,
                        child: const ColoredBox(
                          color: Color(0xff00ff00),
                          child: SizedBox(width: 44, height: 44),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final strip = find.byType(SingleChildScrollView);
      Future<void> check({required bool left, required bool right}) async {
        await tester.pumpAndSettle();
        final surface =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final rect = tester
            .getRect(strip)
            .shift(-tester.getTopLeft(find.byKey(boundary)));
        final bytes = await tester.runAsync(() async {
          final image = await surface.toImage();
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return data!;
        });
        int channel(double x, int c) => bytes!.getUint8(
          4 *
                  (rect.center.dy.floor() * surface.size.width.round() +
                      x.floor()) +
              c,
        );
        // Red minus green distinguishes a translucent key from the neutral
        // capsule in either theme, independently of background brightness.
        int red(double x) => channel(x, 0) - channel(x, 1);
        void edge(double x, int direction, bool faded) {
          final outer = red(x);
          final inner = red(x + direction * 7);
          if (faded) {
            expect(outer, lessThan(95));
            expect(inner, greaterThan(outer + 60));
            expect(inner, lessThan(230));
          } else {
            expect(outer, 255);
            expect(inner, 255);
          }
        }

        edge(rect.left + 3, 1, left);
        edge(rect.right - 4, -1, right);
        expect(red(rect.center.dx), 255);
        expect(red(rect.right + 4), -255);
      }

      await show(240);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: strip, matching: find.byType(Scrollable)),
          )
          .position;
      await check(left: false, right: true);
      position.jumpTo(position.maxScrollExtent / 2);
      await check(left: true, right: true);
      final rect = tester.getRect(strip);
      await tester.tapAt(rect.centerLeft + const Offset(5, 0));
      await tester.tapAt(rect.centerRight - const Offset(5, 0));
      await tester.tapAt(rect.centerRight + const Offset(12, 0));
      expect(taps, 3);
      position.jumpTo(position.maxScrollExtent);
      await check(left: true, right: false);
      await show(540);
      await check(left: false, right: false);
      await show(240);
      await check(left: false, right: true);
    });
  }
}
