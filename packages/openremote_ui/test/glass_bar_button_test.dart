// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  const type = 'openremote_native/bar_button';
  late TestDefaultBinaryMessenger messenger;
  late List<int> ids;

  setUp(() {
    ids = [];
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        expect(call.arguments['viewType'], type);
        ids.add(call.arguments['id'] as int);
      }
      return null;
    });
  });

  Future<void> press(int id) async {
    await messenger.handlePlatformMessage(
      '$type/$id',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('press')),
      null,
    );
  }

  testWidgets('without registration the original control handles input', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ORGlassBarButton.text('Cancel', () => taps++)),
      ),
    );
    expect(ids, isEmpty);
    await tester.tap(find.text('Cancel'));
    expect(taps, 1);
  });

  testWidgets('reuses the view, updates appearance and ignores stale presses', (
    tester,
  ) async {
    var taps = 0;
    Future<void> pump({bool dark = false, bool enabled = true}) async {
      await tester.pumpWidget(
        ORGlassBarScope(
          child: MaterialApp(
            theme: ORTheme.build(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            themeAnimationDuration: Duration.zero,
            home: Scaffold(
              body: ORGlassBarButton.text(
                dark ? 'Mark all read' : '一键已读',
                enabled ? () => taps++ : null,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pump();
    final id = ids.single;
    final view = tester.widget<UiKitView>(find.byType(UiKitView));
    expect(view.creationParams, containsPair('label', '一键已读'));
    expect(view.creationParams, containsPair('enabled', true));
    final updates = <MethodCall>[];
    messenger.setMockMethodCallHandler(MethodChannel('$type/$id'), (
      call,
    ) async {
      updates.add(call);
      return null;
    });
    await press(id);
    await pump();
    expect(updates, isEmpty);
    await pump(dark: true, enabled: false);
    expect(ids, [id]);
    expect(updates.single.method, 'update');
    expect(updates.single.arguments, containsPair('label', 'Mark all read'));
    expect(updates.single.arguments, containsPair('dark', true));
    expect(updates.single.arguments, containsPair('enabled', false));
    await press(id);
    expect(taps, 1);
    await pump();
    await press(id);
    expect(taps, 2);
    await tester.pumpWidget(const SizedBox());
    await press(id);
    expect(taps, 2);
  });

  testWidgets('AppBar dismisses its own route on phone, landscape and iPad', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    Widget page(BuildContext context) => Scaffold(
      appBar: AppBar(
        leading: ORGlassBarButton.leading(context),
        title: const Text('Messages'),
      ),
    );
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          navigatorKey: navigator,
          home: Builder(builder: page),
        ),
      ),
    );
    expect(ids, isEmpty);
    navigator.currentState!.push(MaterialPageRoute<void>(builder: page));
    for (final size in [
      const Size(320, 568),
      const Size(844, 390),
      const Size(1024, 768),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final finder = find.byType(UiKitView);
      expect(tester.getSize(finder), const Size.square(44));
      expect(
        tester.widget<UiKitView>(finder).creationParams,
        containsPair('symbol', 'chevron.backward'),
      );
    }
    await press(ids.single);
    await tester.pumpAndSettle();
    expect(navigator.currentState!.canPop(), isFalse);
  });

  testWidgets('session list top bar adapts text and compact create actions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    for (final compact in [false, true]) {
      await tester.pumpWidget(
        ORGlassBarScope(
          child: MaterialApp(
            theme: ORTheme.build(brightness: Brightness.light),
            home: Scaffold(
              body: ORTopBar(
                backTooltip: '返回设备',
                onBack: () {},
                title: const Text('Remote PC'),
                actions: [
                  if (compact)
                    const ORIconButton(
                      tooltip: '创建会话',
                      icon: AppIcons.add,
                      size: 42,
                    )
                  else
                    const ORButton(
                      label: '创建会话',
                      variant: ORButtonVariant.ghost,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final views = find.byType(UiKitView);
      expect(views, findsNWidgets(2));
      final left = tester.getRect(views.first).left;
      expect(left, closeTo(ORSpace.lg, 0.01));
      expect(390 - tester.getRect(views.last).right, closeTo(left, 0.01));
      final action = tester
          .widgetList<ORGlassBarButton>(find.byType(ORGlassBarButton))
          .last;
      expect(action.label, '创建会话');
      expect(action.symbol, compact ? 'plus' : null);
      expect(action.onPressed, isNull);
    }
  });

  testWidgets('immersive terminal opts out of the glass header', (
    tester,
  ) async {
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          theme: ORTheme.build(brightness: Brightness.dark),
          home: Scaffold(
            body: ORTopBar(
              useGlass: false,
              onBack: () {},
              actions: [ORButton(label: 'action', onPressed: () {})],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(UiKitView), findsNothing);
    expect(find.byType(ORGlassBarButton), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.widgetWithIcon(IconButton, AppIcons.backIos), findsOneWidget);
  });

  testWidgets('compact page top bar fits the 44pt glass back button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          navigatorKey: navigator,
          theme: ORTheme.build(brightness: Brightness.light),
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: ORTopBar.page(compact: true, title: const Text('设置')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final appBarRect = tester.getRect(find.byType(AppBar));
    final backRect = tester.getRect(find.byType(UiKitView));
    expect(appBarRect.height, greaterThanOrEqualTo(44));
    expect(backRect.size, const Size.square(44));
    expect(backRect.top, greaterThanOrEqualTo(appBarRect.top));
    expect(backRect.bottom, lessThanOrEqualTo(appBarRect.bottom));
  });

  testWidgets('ORSwitch uses native Liquid Glass UISwitch inside ORGlassBarScope', (
    tester,
  ) async {
    const switchType = 'openremote_native/switch';
    final switchIds = <int>[];
    final createdParams = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        expect(args['viewType'], switchType);
        switchIds.add(args['id'] as int);
        createdParams.add(
          Map<Object?, Object?>.from(
            const StandardMessageCodec().decodeMessage(
              ByteData.sublistView(args['params'] as Uint8List),
            ) as Map,
          ),
        );
      }
      return null;
    });

    final updates = <Map<Object?, Object?>>[];
    bool value = false;
    bool? received;
    Future<void> pump({
      required Brightness brightness,
      required ORAccent accent,
      required bool on,
      bool useGlass = true,
      bool scoped = true,
    }) async {
      Widget tree = MaterialApp(
        theme: ORTheme.build(brightness: brightness, accent: accent),
        home: Scaffold(
          body: ORSwitch(
            value: on,
            useGlass: useGlass,
            onChanged: (v) {
              received = v;
              value = v;
            },
          ),
        ),
      );
      if (scoped) tree = ORGlassBarScope(child: tree);
      await tester.pumpWidget(tree);
      await tester.pumpAndSettle();
    }

    await pump(brightness: Brightness.light, accent: ORAccent.blue, on: false);
    expect(switchIds, hasLength(1));
    expect(createdParams.single['value'], isFalse);
    expect(createdParams.single['enabled'], isTrue);
    expect(createdParams.single['dark'], isFalse);
    expect(
      createdParams.single['tint'],
      ORAccent.blue.resolve(Brightness.light).toARGB32(),
    );

    final id = switchIds.single;
    final viewChannel = MethodChannel('$switchType/$id');
    messenger.setMockMethodCallHandler(viewChannel, (call) async {
      if (call.method == 'update') {
        updates.add(Map<Object?, Object?>.from(call.arguments as Map));
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(viewChannel, null));

    await messenger.handlePlatformMessage(
      viewChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('changed', true),
      ),
      null,
    );
    expect(received, isTrue);
    expect(value, isTrue);

    await pump(brightness: Brightness.dark, accent: ORAccent.purple, on: true);
    expect(updates, isNotEmpty);
    expect(updates.last['value'], isTrue);
    expect(updates.last['dark'], isTrue);
    expect(
      updates.last['tint'],
      ORAccent.purple.resolve(Brightness.dark).toARGB32(),
    );

    await pump(
      brightness: Brightness.dark,
      accent: ORAccent.purple,
      on: true,
      useGlass: false,
    );
    expect(find.byType(UiKitView), findsNothing);
    expect(find.byType(ORPressable), findsOneWidget);
  });

  testWidgets('ORTopBar paints pure-Flutter title before glass UiKitView buttons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          theme: ORTheme.build(brightness: Brightness.light),
          home: Scaffold(
            appBar: ORTopBar(
              onBack: () {},
              backTooltip: '返回',
              title: const Text('全部设备'),
              actions: [
                ORGlassBarButton.icon(
                  'ellipsis',
                  ORIconButton(icon: AppIcons.moreHoriz, tooltip: '更多', onPressed: () {}),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final layout = tester.widget<CustomMultiChildLayout>(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byWidgetPredicate(
          (w) => w is CustomMultiChildLayout && w.children.length == 3,
        ),
      ),
    );
    final ids = layout.children.map((c) => (c as LayoutId).id.toString()).toList();
    expect(ids.first, contains('middle'));
    expect(ids[1], contains('leading'));
    expect(ids[2], contains('trailing'));
    expect(find.descendant(of: find.byType(AppBar), matching: find.byType(UiKitView)), findsNWidgets(2));
  });

  testWidgets('ORSwitch defers native UiKitView while its route is animating', (
    tester,
  ) async {
    var creates = 0;
    var disposes = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        expect((call.arguments as Map)['viewType'], 'openremote_native/switch');
        creates++;
      } else if (call.method == 'dispose') {
        disposes++;
      }
      return null;
    });

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          navigatorKey: navigator,
          theme: ORTheme.build(brightness: Brightness.light),
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );

    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: Center(child: ORSwitch(value: true, onChanged: (_) {})),
        ),
      ),
    );
    await tester.pump();
    expect(creates, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ORSwitch), findsOneWidget);
    expect(find.byType(UiKitView), findsNothing);
    expect(creates, 0);

    await tester.pumpAndSettle();
    expect(find.byType(UiKitView), findsOneWidget);
    expect(creates, 1);
    expect(disposes, 0);
  });

  testWidgets('ORGlassBarButton drops UiKitView while covered by a route transition', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          navigatorKey: navigator,
          theme: ORTheme.build(brightness: Brightness.light),
          home: Scaffold(
            body: Center(
              child: ORGlassBarButton(
                label: '全部设备',
                onPressed: () {},
                fallback: const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(UiKitView), findsOneWidget);

    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('next')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(UiKitView, skipOffstage: false), findsNothing);
    expect(find.text('全部设备'), findsOneWidget);

    await tester.pumpAndSettle();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(UiKitView), findsOneWidget);
  });

  testWidgets('ORTopBar aligns trailing actions with pagePadding on glass and non-glass mobile', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    // Non-glass mobile (Android / iOS < 26): ORTopBar + ORTopBar.page.
    for (final usePage in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(brightness: Brightness.light),
          home: Scaffold(
            appBar: usePage
                ? ORTopBar.page(
                    title: const Text('最近连接'),
                    actions: [
                      ORButton(
                        label: '清空',
                        variant: ORButtonVariant.ghost,
                        size: ORButtonSize.small,
                        onPressed: () {},
                      ),
                    ],
                  )
                : ORTopBar(
                    onBack: () {},
                    backTooltip: '返回',
                    title: const Text('设备主页'),
                    actions: [
                      ORIconButton(
                        icon: AppIcons.moreHoriz,
                        tooltip: '更多',
                        onPressed: () {},
                      ),
                    ],
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = usePage
          ? find.byType(ORButton)
          : find.byType(ORIconButton);
      expect(390 - tester.getRect(action).right, closeTo(ORSpace.lg, 0.01));
    }

    // Opting out of glass (e.g. terminal console) still respects pagePadding.
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          theme: ORTheme.build(brightness: Brightness.dark),
          home: Scaffold(
            appBar: ORTopBar(
              useGlass: false,
              onBack: () {},
              backTooltip: '返回',
              actions: [
                ORIconButton(
                  icon: AppIcons.moreHoriz,
                  tooltip: '更多',
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      390 - tester.getRect(find.byType(ORIconButton)).right,
      closeTo(ORSpace.lg, 0.01),
    );

    // Glass mobile (iOS 26): leading and trailing mirror pagePadding (16pt).
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ORGlassBarScope(
        child: MaterialApp(
          navigatorKey: navigator,
          theme: ORTheme.build(brightness: Brightness.light),
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: ORTopBar.page(
            title: const Text('收藏设备'),
            actions: [
              ORIconButton(
                icon: AppIcons.add,
                tooltip: '添加收藏设备',
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final views = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(UiKitView),
    );
    expect(views, findsNWidgets(2));
    final leadingRect = tester.getRect(views.first);
    final trailingRect = tester.getRect(views.last);
    expect(leadingRect.left, closeTo(ORSpace.lg, 0.01));
    expect(390 - trailingRect.right, closeTo(ORSpace.lg, 0.01));
    expect(390 - trailingRect.right, closeTo(leadingRect.left, 0.01));
  });
}
