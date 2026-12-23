// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/mock.dart';
import 'package:openremote_app/pages/phone_session.dart';
import 'package:openremote_app/pages/quick_launch.dart';
import 'package:openremote_app/pages/session.dart';
import 'package:openremote_app/pages/session/app_launcher.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('openremote_native/remote');
const _app = QuickLaunchApp('win:0123456789abcdef', 'Demo Tool');

Widget _shell(Widget child) => MaterialApp(
  locale: const Locale('zh'),
  supportedLocales: const [Locale('zh'), Locale('en')],
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  theme: ORTheme.build(brightness: Brightness.light),
  home: Scaffold(body: child),
);

Future<void> _event(
  WidgetTester tester,
  String id,
  Map<String, Object> event,
) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(
      MethodCall('viewerEvent', {'id': id, 'event': event}),
    ),
    (_) {},
  );
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final layout in [
    ('phone', const Size(390, 844)),
    ('desktop', const Size(920, 840)),
  ]) {
    testWidgets(
      '${layout.$1} empty state fills the row and opens the app picker without a viewer',
      (tester) async {
        tester.view.physicalSize = layout.$2;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final state = AppState(appearance: ORAppearance());
        addTearDown(state.dispose);
        final target = mockDevices[1];
        await state.saveQuickLaunchApps(target, '', const []);
        await tester.pumpWidget(
          _shell(
            DeviceQuickLaunch(
              state: state,
              device: target,
              canLaunch: false,
              onLaunch: (_) =>
                  fail('opening the picker must not start a session'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tile = find.byType(ORAddTile);
        expect(tester.getSize(tile).width, layout.$2.width);
        await tester.tapAt(
          tester.getRect(tile).centerRight - const Offset(12, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('共有 3 个应用可添加'), findsOneWidget);
      },
    );
  }

  testWidgets('offline desktop keeps the full-width add tile disabled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(920, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(appearance: ORAppearance());
    addTearDown(state.dispose);
    const target = MockDevice(
      id: 'offline-desktop',
      name: 'Offline desktop',
      platform: ORDevicePlatform.macos,
      presence: ORPresence.offline,
      os: 'macOS',
    );
    await state.saveQuickLaunchApps(target, '', const []);
    await tester.pumpWidget(
      _shell(
        DeviceQuickLaunch(
          state: state,
          device: target,
          canLaunch: false,
          onLaunch: (_) => fail('offline devices must not launch'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byType(ORAddTile);
    expect(tester.getSize(tile).width, 920);
    expect(tester.widget<ORAddTile>(tile).onTap, isNull);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(ORDialog), findsNothing);
  });

  testWidgets(
    'phone picker searches, selects and manages pins; offline still permits removal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState(appearance: ORAppearance());
      addTearDown(state.dispose);
      final opened = <String>[];
      // The first entry in the demo catalog is already pinned.
      final catalog = await state.appCatalog(mockDevices[1]);
      final selectedName = catalog[1].name;
      final otherName = catalog[2].name;
      final query = selectedName.substring(0, 3).toLowerCase();

      Future<void> show({required bool online}) async {
        final target = mockDevices[1];
        await tester.pumpWidget(
          _shell(
            SingleChildScrollView(
              child: DeviceQuickLaunch(
                state: state,
                device: online
                    ? target
                    : MockDevice(
                        id: target.id,
                        name: target.name,
                        platform: target.platform,
                        presence: ORPresence.offline,
                        os: target.os,
                      ),
                canLaunch: online,
                onLaunch: (app) => opened.add(app.name),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(online: true);
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('共有 2 个应用可添加'), findsOneWidget);
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(find.text(otherName), findsNothing);
      await tester.tap(find.text(selectedName));
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      await tester.tap(find.text(otherName));
      await tester.pump();
      await tester.tap(
        find.descendant(of: find.byType(ORDialog), matching: find.text('添加')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(selectedName));
      expect(opened, [selectedName]);
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      final selectedTile = find
          .ancestor(
            of: find.text(selectedName),
            matching: find.byType(ORPressable),
          )
          .first;
      await tester.tap(
        find.descendant(of: selectedTile, matching: find.byTooltip('前移')),
      );
      await tester.pumpAndSettle();
      expect(
        (await state.quickLaunchApps(mockDevices[1])).items.first.name,
        selectedName,
      );

      await show(online: false);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(selectedName));
      expect(opened, [selectedName]);
      expect(tester.widget<ORAddTile>(find.byType(ORAddTile)).onTap, isNull);
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: selectedTile, matching: find.byTooltip('移除')),
      );
      await tester.pumpAndSettle();
      expect(find.text(selectedName), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final phone in [false, true]) {
    for (final approval in ['control', 'view', 'deny']) {
      testWidgets(
        '${phone ? 'phone' : 'desktop'} waits for $approval and launches once only with control',
        (tester) async {
          if (phone) {
            tester.view.display.size = const Size(390, 844);
            addTearDown(tester.view.display.resetSize);
          }
          tester.view.physicalSize = phone
              ? const Size(390, 844)
              : const Size(1280, 820);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final calls = <Map<Object?, Object?>>[];
          final id = 'quick-$phone-$approval';
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(_channel, (call) async {
            if (call.method == 'viewerStart') return {'id': id, 'textureId': 1};
            if (call.method == 'viewerLaunch') {
              calls.add(call.arguments as Map<Object?, Object?>);
            }
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
          final launcher = SessionAppLauncher(initial: _app);
          addTearDown(launcher.dispose);
          const remote = RemoteTarget(
            server: 'https://relay.example.com',
            token: 'test',
            source: 'source',
            target: 'target',
            platform: 'windows',
            launchApp: _app,
          );
          await tester.pumpWidget(
            _shell(
              phone
                  ? PhoneSessionPage(
                      deviceName: 'Windows',
                      remote: remote,
                      launcher: launcher,
                    )
                  : SessionPreviewPage(
                      deviceName: 'Windows',
                      remote: remote,
                      launcher: launcher,
                    ),
            ),
          );
          await tester.pump();
          await _event(tester, id, {'kind': 'state', 'state': 'waiting'});
          expect(calls, isEmpty);
          if (approval == 'deny') {
            await _event(tester, id, {'kind': 'error', 'error': '控制被拒绝'});
            expect(find.text('当前会话无法启动 Demo Tool'), findsOneWidget);
          } else {
            await _event(tester, id, {'kind': 'accepted', 'mode': approval});
            expect(calls, isEmpty);
            await _event(tester, id, {'kind': 'state', 'state': 'connected'});
            await _event(tester, id, {'kind': 'launch-ready'});
            await _event(tester, id, {'kind': 'launch-ready'});
            await _event(tester, id, {'kind': 'video-applied'});
            if (approval == 'control') {
              expect(calls, hasLength(1));
              expect(calls.single['appId'], _app.appId);
              await _event(tester, id, {
                'kind': 'launch-result',
                'id': calls.single['requestId'] as String,
                'ok': true,
                'status': 'launched',
              });
              expect(find.text('已打开 Demo Tool'), findsOneWidget);
              launcher.request(_app);
              await tester.pump();
              expect(calls, hasLength(2));
              expect(calls.first['requestId'], isNot(calls.last['requestId']));

              await _event(tester, id, {
                'kind': 'video-size', 'width': 1920, 'height': 1080,
              });
              await tester.pumpAndSettle();
              if (phone) {
                await tester.tap(find.text('操作').first);
                await tester.pumpAndSettle();
                expect(find.text('旋转屏幕'), findsOneWidget);
              } else {
                final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
                await mouse.addPointer(location: Offset.zero);
                addTearDown(mouse.removePointer);
                await mouse.moveTo(tester.getCenter(find.text('工具')));
                await tester.pumpAndSettle();
                expect(find.text('文件传输'), findsOneWidget);
              }
              expect(find.text('快速启动'), findsNothing);
            } else {
              expect(find.text('会话仅允许观看，未启动 Demo Tool'), findsOneWidget);
            }
          }
          if (approval != 'control') expect(calls, isEmpty);
          await _event(tester, id, {'kind': 'ended'});
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 5));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
