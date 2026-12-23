// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('loading buttons keep their icon slot and block activation', (
    tester,
  ) async {
    var taps = 0;
    Future<void> render(bool busy) => tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.dark),
        home: Scaffold(
          body: Row(
            children: [
              ORButton(
                label: 'Search',
                icon: ORIcons.refresh,
                size: ORButtonSize.small,
                variant: ORButtonVariant.ghost,
                loading: busy,
                onPressed: () => taps++,
              ),
              ORIconButton(
                size: 26,
                tooltip: 'Refresh',
                icon: ORIcons.refresh,
                loading: busy,
                onPressed: () => taps++,
              ),
            ],
          ),
        ),
      ),
    );
    final buttons = [find.byType(ORButton), find.byType(ORIconButton)];
    await render(false);
    final idle = buttons.map(tester.getRect).toList();
    expect(idle.last.size, const Size.square(26));
    await render(true);
    expect(find.byType(ORLoading), findsNWidgets(2));
    expect(find.byIcon(ORIcons.refresh), findsNothing);
    expect(buttons.map(tester.getRect), orderedEquals(idle));
    for (final button in buttons) {
      await tester.tap(button);
    }
    expect(taps, 0);
    await render(false);
    expect(find.byType(ORLoading), findsNothing);
    for (final button in buttons) {
      await tester.tap(button);
    }
    expect(taps, 2);
  });

  testWidgets('ORLoadingState centers ORLoading with message below and no CircularProgressIndicator', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        home: const Scaffold(
          body: ORLoadingState(message: '正在读取文件…'),
        ),
      ),
    );

    expect(find.byType(ORLoadingState), findsOneWidget);
    expect(find.byType(ORLoading), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('正在读取文件…'), findsOneWidget);

    final spinnerRect = tester.getRect(find.byType(ORLoading));
    final textRect = tester.getRect(find.text('正在读取文件…'));
    expect(textRect.top, greaterThan(spinnerRect.bottom));
    expect((spinnerRect.center.dx - textRect.center.dx).abs(), lessThan(1.0));
  });

  testWidgets('ORLoadingState honors custom color and size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.dark),
        home: const Scaffold(
          body: ORLoadingState(
            message: '正在连接设备…',
            size: 32,
            strokeWidth: 3,
            color: Colors.white,
            textColor: Colors.white,
          ),
        ),
      ),
    );

    final spinner = tester.widget<ORLoading>(find.byType(ORLoading));
    expect(spinner.size, 32);
    expect(spinner.strokeWidth, 3);
    expect(spinner.color, Colors.white);

    final label = tester.widget<Text>(find.text('正在连接设备…'));
    expect(label.style?.color, Colors.white);
  });
}
