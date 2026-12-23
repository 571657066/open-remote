// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('toast text uses the design-system style, not the debug fallback', (tester) async {
    late BuildContext page;
    // No Scaffold or Material above the page, like the phone session page.
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.dark, accent: ORAccent.blue),
      home: Builder(builder: (context) {
        page = context;
        return const SizedBox.expand();
      }),
    ));
    showOUToast(page, '视频设置不可用', surfaceKey: const ValueKey('toast-box'));
    await tester.pump();
    final style = DefaultTextStyle.of(tester.element(find.text('视频设置不可用'))).style
        .merge(tester.widget<Text>(find.text('视频设置不可用')).style);
    expect(style.decoration, TextDecoration.none);
    expect(style.color, page.or.colors.textPrimary);

    // Toast surface is centred in the viewport.
    final center = tester.getCenter(find.byKey(const ValueKey('toast-box')));
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect((center.dx - size.width / 2).abs(), lessThan(2));
    expect((center.dy - size.height / 2).abs(), lessThan(2));

    // Close button dismisses the toast ahead of schedule.
    await tester.tap(find.byIcon(AppIcons.close));
    await tester.pumpAndSettle();
    expect(find.text('视频设置不可用'), findsNothing);
  });

  testWidgets('ORPopoverCard renders with a macOS-style arrow inside showOUPopover', (tester) async {
    late BuildContext anchorCtx;
    await tester.pumpWidget(MaterialApp(
      theme: ORTheme.build(brightness: Brightness.light, accent: ORAccent.blue),
      home: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Builder(builder: (context) {
            anchorCtx = context;
            return const SizedBox(width: 34, height: 34);
          }),
        ),
      ),
    ));

    showOUPopover<void>(
      anchorCtx,
      builder: (context) => const ORPopoverCard(
        width: 240,
        child: Text('带箭头的气泡'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('带箭头的气泡'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ORPopoverCard),
        matching: find.byType(ClipPath),
      ),
      findsWidgets,
    );
  });

  testWidgets('multiple toasts stack and dismiss one by one, updating with theme changes', (tester) async {
    final appearance = ORAppearance(themeMode: ThemeMode.light);
    late BuildContext page;
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: appearance,
        builder: (context, _) => MaterialApp(
          themeMode: appearance.themeMode,
          theme: ORTheme.build(brightness: Brightness.light, accent: ORAccent.blue),
          darkTheme: ORTheme.build(brightness: Brightness.dark, accent: ORAccent.blue),
          themeAnimationDuration: Duration.zero,
          home: Builder(builder: (context) {
            page = context;
            return const SizedBox.expand();
          }),
        ),
      ),
    );

    showOUToast(page, '第一条');
    showOUToast(page, '第二条');
    await tester.pump();

    // Both toasts are stacked in the deck with the newest on front.
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);

    // Switching light -> dark updates visible toast text colour immediately.
    appearance.themeMode = ThemeMode.dark;
    await tester.pump();
    final darkColor = DefaultTextStyle.of(tester.element(find.text('第二条'))).style.color;
    expect(darkColor, ORColors.dark(ORAccent.blue).textPrimary);

    // Front toast dismisses first; the stacked toast behind glides forward.
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('第二条'), findsNothing);
    expect(find.text('第一条'), findsOneWidget);

    // Promoted toast then dismisses cleanly.
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pump();
    expect(find.text('第一条'), findsNothing);
  });
}
