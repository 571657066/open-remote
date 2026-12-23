// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/services.dart';
import 'package:openremote_app/pages/assist_recents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/pages/assist.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_client/openremote_client.dart' show formatAssistId;
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

TextEditingValue _type(String old, String next, [int? caret]) =>
    const AssistIdInputFormatter().formatEditUpdate(
      TextEditingValue(
        text: old,
        selection: TextSelection.collapsed(offset: old.length),
      ),
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: caret ?? next.length),
      ),
    );

void main() {
  group('AssistIdInputFormatter', () {
    test('groups digits 3-3-3 and caps at nine', () {
      expect(_type('', '1').text, '1');
      expect(_type('123', '1234').text, '123 4');
      expect(_type('123 456', '123 4567').text, '123 456 7');
      expect(_type('', '1234567890').text, '123 456 789');
      expect(_type('', '12a-3 4').text, '123 4');
    });

    test('keeps the caret after the same digit', () {
      // Insert "9" after "12" in "123 456".
      final v = _type('123 456', '1293 456', 3);
      expect(v.text, '129 345 6');
      expect(v.selection.baseOffset, 3);
      // Backspace right after a group space deletes the digit before it.
      final back = _type('123 4', '1234', 3);
      expect((back.text, back.selection.baseOffset), ('124', 2));
    });
  });

  group('parseAssistInvite', () {
    test('reads the ID and code from a shared invite', () {
      final invite = parseAssistInvite(
        '我正在使用开源远控协助，设备 ID：123 456 789，设备验证码：TESTCODE',
      );
      expect(invite?.id, '123456789');
      expect(invite?.code, 'TESTCODE');
      final en = parseAssistInvite(
        'Connect to me on Open Remote — Device ID: 123 456 789, Code: ab12cd',
      );
      expect((en?.id, en?.code), ('123456789', 'ab12cd'));
    });

    test('accepts a bare ID and rejects other numbers', () {
      expect(parseAssistInvite('123-456-789')?.id, '123456789');
      expect(parseAssistInvite('123456789')?.code, isNull);
      expect(parseAssistInvite('call 1234567890'), isNull);
      expect(parseAssistInvite('12345'), isNull);
    });
  });

  Future<AppState> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    AppState.demoMode = true;
    addTearDown(() => AppState.demoMode = false);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const OpenRemoteApp());
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(ORTabBar), matching: find.text('远程协助')),
    );
    await tester.pumpAndSettle();
    return AppScope.of(tester.element(find.byType(ORTabBar)));
  }

  testWidgets('add favorite sheet validates the ID and saves a named device', (
    tester,
  ) async {
    final state = await open(tester);
    await tester.tap(find.text('收藏设备'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加收藏设备'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(3));
    final surface = find.byKey(const ValueKey('add-favorite-surface'));
    final light = tester.widget<Material>(surface).color;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();
    expect(tester.widget<Material>(surface).color, isNot(light));
    expect(
      tester.widget<Material>(surface).color,
      tester.element(surface).or.colors.surface,
    );
    expect(tester.getSize(surface).height, 441);
    expect(tester.getSize(fields.first), const Size(350, 44));
    expect(tester.getCenter(find.text('添加收藏设备')).dx, closeTo(195, 1));
    final add = find.widgetWithText(FilledButton, '添加');
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    expect(
      tester.widget<TextField>(fields.first).keyboardType,
      TextInputType.number,
    );
    await tester.enterText(fields.first, '123');
    await tester.pump();
    expect(tester.widget<FilledButton>(add).onPressed, isNull);
    await tester.enterText(fields.first, state.favorites.first.assistId);
    await tester.pump();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('该设备已在收藏列表中'), findsOneWidget);
    await tester.enterText(fields.first, '123 456 789');
    await tester.enterText(fields.at(1), 'test');
    await tester.pump();
    expect(tester.widget<TextField>(fields.at(1)).obscureText, isTrue);
    await tester.enterText(fields.last, 'A' * 42);
    await tester.pump();
    expect(find.text('40/40'), findsOneWidget);
    await tester.enterText(fields.last, '书房电脑');
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(add).dy, lessThanOrEqualTo(514));
    await tester.tap(add);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('已添加到收藏设备'), findsOneWidget);
    expect(find.text('书房电脑'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'phone assist has a separate ID and code step and fixed confirmation',
    (tester) async {
      await open(tester);
      expect(find.text('伙伴的设备 ID'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(ORDeviceThumbCard), findsNothing);
      expect(find.text('本设备'), findsNothing);
      ORButton button(String title) =>
          tester.widget<ORButton>(find.widgetWithText(ORButton, title));
      expect(button('开始远控').onPressed, isNull);
      expect(
        tester.widget<TextField>(find.byType(TextField)).keyboardType,
        TextInputType.number,
      );
      await tester.enterText(find.byType(TextField), '123456789');
      await tester.pump();
      expect(find.text('123 456 789'), findsOneWidget);
      await tester.tap(find.text('开始远控'));
      await tester.pumpAndSettle();
      expect(find.byType(ORTabBar), findsNothing);
      expect(tester.getCenter(find.text('输入设备码')).dx, closeTo(195, 1));
      expect(find.byType(TextField), findsNWidgets(2));
      final id = find.byType(TextField).first;
      await tester.enterText(id, '123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('请输入 9 位数字设备 ID'), findsOneWidget);
      expect(button('连接').onPressed, isNull);
      await tester.enterText(id, '123456789');
      await tester.pumpAndSettle();
      expect(button('连接').onPressed, isNotNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.widgetWithText(ORButton, '连接')).dy,
        lessThan(544),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'paste invite, clear verification on ID change, recent and favorites pages',
    (tester) async {
      final state = await open(tester);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': 'ID: 123 456 789 Code: Ab123'};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byTooltip('粘贴'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始远控'));
      await tester.pumpAndSettle();
      String code() => tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!
          .text;
      expect(code(), 'Ab123');
      await tester.enterText(find.byType(TextField).first, '123456780');
      await tester.pump();
      expect(code(), isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近连接'));
      await tester.pumpAndSettle();
      expect(find.byType(OREmptyState), findsOneWidget);
      expect(find.byType(ORTabBar), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏设备'));
      await tester.pumpAndSettle();
      expect(find.byType(ORTabBar), findsNothing);
      expect(find.byType(ORDeviceThumbCard), findsNWidgets(2));
      final enabled = state.favorites.singleWhere((f) => f.acceptsAssist);
      final disabled = state.favorites.singleWhere((f) => !f.acceptsAssist);
      expect(find.text(enabled.displayName), findsOneWidget);
      expect(find.text(formatAssistId(enabled.assistId)), findsOneWidget);
      expect(
        find.text('${formatAssistId(disabled.assistId)} · 未开启协助'),
        findsOneWidget,
      );
      await tester.longPress(find.text(disabled.displayName));
      await tester.pumpAndSettle();
      expect(find.text('编辑收藏设备'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('recent IDs are scoped, deduplicated, bounded and clearable', () async {
    SharedPreferences.setMockInitialValues({});
    final history = AssistRecents('server', 'user');
    for (var i = 0; i < 21; i++) {
      await history.record((123456780 + i).toString());
    }
    await history.record('123 456 781');
    await history.record('invalid');
    final ids = await history.read();
    expect(ids.length, 20);
    expect(ids.first, '123456781');
    expect(await AssistRecents('other', 'user').read(), isEmpty);
    expect(await AssistRecents('server', 'other').read(), isEmpty);
    await history.clear();
    expect(await history.read(), isEmpty);
  });

  testWidgets('iOS glass add-favorite sheet uses ORGlassBarButton for cancel', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    AppState.demoMode = true;
    addTearDown(() => AppState.demoMode = false);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final messenger = tester.binding.defaultBinaryMessenger;
    final buttonIds = <String, int>{};
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        if (args['viewType'] == 'openremote_native/bar_button') {
          final params = const StandardMessageCodec().decodeMessage(
            ByteData.sublistView(args['params'] as Uint8List),
          ) as Map;
          buttonIds[params['label'] as String] = args['id'] as int;
        }
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        null,
      ),
    );

    await tester.pumpWidget(const ORGlassBarScope(child: OpenRemoteApp()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(ORTabBar), matching: find.text('远程协助')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏设备'));
    await tester.pumpAndSettle();
    // Tap the add button in PhoneFavoritesPage.
    expect(buttonIds, contains('添加收藏设备'));
    await messenger.handlePlatformMessage(
      'openremote_native/bar_button/${buttonIds['添加收藏设备']}',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('press')),
      null,
    );
    await tester.pumpAndSettle();

    final surface = find.byKey(const ValueKey('add-favorite-surface'));
    expect(surface, findsOneWidget);
    final cancel = find.descendant(
      of: surface,
      matching: find.byWidgetPredicate(
        (w) => w is ORGlassBarButton && w.label == '取消',
      ),
    );
    expect(cancel, findsOneWidget);
    final cancelView = find.descendant(
      of: cancel,
      matching: find.byType(UiKitView),
    );
    expect(cancelView, findsOneWidget);
    expect(390 - tester.getRect(cancelView).right, closeTo(ORSpace.lg, 0.5));
    expect(buttonIds, contains('取消'));

    await messenger.handlePlatformMessage(
      'openremote_native/bar_button/${buttonIds['取消']}',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('press')),
      null,
    );
    await tester.pumpAndSettle();
    expect(surface, findsNothing);
  });

  for (final glass in [false, true]) {
    testWidgets(
      'favorites and recent top bar actions align with pagePadding (${glass ? "iOS glass" : "Android"})',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        AppState.demoMode = true;
        addTearDown(() => AppState.demoMode = false);
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        if (glass) {
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
            call,
          ) async => null);
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              SystemChannels.platform_views,
              null,
            ),
          );
        }

        await tester.pumpWidget(
          glass
              ? const ORGlassBarScope(child: OpenRemoteApp())
              : const OpenRemoteApp(),
        );
        await tester.pumpAndSettle();
        final g = AppScope.of(tester.element(find.byType(ORTabBar)));
        await tester.runAsync(
          () => AssistRecents(g.server, g.userName).record('123456789'),
        );
        await tester.tap(
          find.descendant(of: find.byType(ORTabBar), matching: find.text('远程协助')),
        );
        await tester.pumpAndSettle();

        // 1. PhoneFavoritesPage (+ action)
        await tester.tap(find.text('收藏设备'));
        await tester.pumpAndSettle();
        final favCardRect = tester.getRect(find.byType(ORDeviceThumbCard).first);
        expect(390 - favCardRect.right, closeTo(ORSpace.lg, 0.01));
        if (glass) {
          final views = find.descendant(
            of: find.byType(ORTopBar),
            matching: find.byType(UiKitView),
          );
          expect(views, findsNWidgets(2));
          expect(tester.getRect(views.first).left, closeTo(ORSpace.lg, 0.01));
          expect(390 - tester.getRect(views.last).right, closeTo(ORSpace.lg, 0.01));
        } else {
          final addAction = find.descendant(
            of: find.byType(ORTopBar),
            matching: find.byType(ORIconButton),
          );
          expect(390 - tester.getRect(addAction).right, closeTo(ORSpace.lg, 0.01));
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 2. Recent connections page (清空 action)
        await tester.tap(find.text('最近连接'));
        await tester.pumpAndSettle();
        final recentGroupRect = tester.getRect(find.byType(ORListGroup).first);
        expect(390 - recentGroupRect.right, closeTo(ORSpace.lg, 0.01));
        if (glass) {
          final views = find.descendant(
            of: find.byType(ORTopBar),
            matching: find.byType(UiKitView),
          );
          expect(views, findsNWidgets(2));
          expect(tester.getRect(views.first).left, closeTo(ORSpace.lg, 0.01));
          expect(390 - tester.getRect(views.last).right, closeTo(ORSpace.lg, 0.01));
        } else {
          final clearAction = find.descendant(
            of: find.byType(ORTopBar),
            matching: find.widgetWithText(ORButton, '清空'),
          );
          expect(clearAction, findsOneWidget);
          expect(390 - tester.getRect(clearAction).right, closeTo(ORSpace.lg, 0.01));
        }
      },
    );
  }
}
