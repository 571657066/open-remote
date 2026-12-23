// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('square dock cells reach the right edge past the safe inset', (
    tester,
  ) async {
    final taps = <int>[];
    const rightInset = 20.0;
    const height = 400.0;
    const itemCount = 5;
    final theme = ORTheme.build(brightness: Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: MediaQuery(
              data: const MediaQueryData(
                padding: EdgeInsets.only(right: rightInset),
              ),
              child: SizedBox(
                height: height,
                child: ORSessionDock(
                  axis: Axis.vertical,
                  items: [
                    for (var index = 0; index < itemCount; index++)
                      ORDockItem(
                        icon: AppIcons.tune,
                        label: 'Action $index',
                        onTap: () => taps.add(index),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final dock = tester.getRect(find.byType(ORSessionDock));
    const side = height / itemCount;
    expect(dock.size, const Size(side, height));
    expect(dock.right, tester.getRect(find.byType(Align).first).right);
    expect(
      find.descendant(
        of: find.byType(ORSessionDock),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    final highlight = find.byWidgetPredicate((widget) {
      return widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == const Color(0x33FFFFFF);
    });

    final press = await tester.startGesture(dock.topLeft + const Offset(2, 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.getRect(highlight),
      Rect.fromLTWH(dock.left, dock.top, side, side),
    );
    await press.cancel();
    await tester.pumpAndSettle();
    expect(highlight, findsNothing);
    expect(taps, isEmpty);

    for (var index = 0; index < itemCount; index++) {
      final top = dock.top + index * side;
      await tester.tapAt(Offset(dock.left + 2, top + 2));
      await tester.pump();
      expect(
        tester.getRect(highlight),
        Rect.fromLTWH(dock.left, top, side, side),
      );
      await tester.tapAt(Offset(dock.left + side - 2, top + side - 2));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(highlight, findsNothing);
    }
    expect(taps, [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]);
  });

  testWidgets('disabled dock items dim to OROpacity.disabled and ignore taps', (
    tester,
  ) async {
    for (final axis in [Axis.horizontal, Axis.vertical]) {
      var enabledTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(brightness: Brightness.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: axis == Axis.horizontal ? 360 : null,
                height: axis == Axis.vertical ? 300 : null,
                child: ORSessionDock(
                  axis: axis,
                  items: [
                    const ORDockItem(icon: AppIcons.keyboardAlt, label: 'Disabled'),
                    ORDockItem(
                      icon: AppIcons.tune,
                      label: 'Enabled',
                      onTap: () => enabledTaps++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final disabledOpacity = tester.widget<AnimatedOpacity>(
        find
            .ancestor(
              of: find.text('Disabled'),
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );
      final enabledOpacity = tester.widget<AnimatedOpacity>(
        find
            .ancestor(
              of: find.text('Enabled'),
              matching: find.byType(AnimatedOpacity),
            )
            .first,
      );
      expect(disabledOpacity.opacity, OROpacity.disabled);
      expect(enabledOpacity.opacity, 1.0);

      final disabledPressable = tester.widget<ORPressable>(
        find.widgetWithText(ORPressable, 'Disabled'),
      );
      expect(disabledPressable.onTap, isNull);

      await tester.tap(find.text('Disabled'));
      await tester.pumpAndSettle();
      expect(enabledTaps, 0);

      await tester.tap(find.text('Enabled'));
      await tester.pumpAndSettle();
      expect(enabledTaps, 1);
    }
  });
}
