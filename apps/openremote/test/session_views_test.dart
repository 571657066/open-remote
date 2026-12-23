// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/session_coordinator.dart';
import 'package:openremote_app/pages/session/session_ipc_protocol.dart';
import 'package:openremote_app/pages/session/session_multiscreen.dart';
import 'package:openremote_app/pages/session/session_toolbar.dart';
import 'package:openremote_app/pages/session/session_views.dart';
import 'package:openremote_app/pages/session/session_viewport_page.dart';
import 'package:openremote_app/pages/session/session_window_shell.dart';
import 'package:openremote_ui/openremote_ui.dart';

class _DockClient extends LocalSessionClient {
  _DockClient(super.coordinator);
  final reasons = <String>[];
  @override
  final ValueNotifier<WindowViewportState> viewport = ValueNotifier(
    const WindowViewportState(
      viewportId: 'display:1',
      kind: ViewportKind.display,
      slot: 1,
      epoch: 1,
      streamToken: 'token1',
    ),
  );
  @override
  Future<void> detach({required String reason}) async {
    reasons.add(reason);
  }
}

void main() {
  testWidgets('Mac drag end checks the native strip and docks exactly once', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final session = SessionCoordinator(deviceName: 'Mac');
    final client = _DockClient(session);
    addTearDown(session.dispose);
    addTearDown(client.viewport.dispose);
    const channel = MethodChannel('openremote_native/remote');
    final messenger = tester.binding.defaultBinaryMessenger;
    var inside = false, closed = 0;
    final checks = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'streamAttachWindow') return true;
      if (call.method == 'streamCheckDockDrop') {
        checks.add(call.arguments);
        return inside;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        home: SessionViewportPage(
          client: client,
          nativeViewOverride: const SizedBox.expand(),
          onCloseWindow: () {
            closed++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> drop() async {
      await messenger.handlePlatformMessage(
        'openremote_native',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('windowDragEnded'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await drop();
    expect(closed, 0);
    inside = true;
    await drop();
    await drop();
    expect(closed, 1);
    expect(checks, [
      {'token': 'token1'},
      {'token': 'token1'},
    ]);
    expect(client.reasons, ['dock_drop']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('route pointer and key events to the current viewport', () {
    const app = WindowViewportState(
      viewportId: 'window:1',
      kind: ViewportKind.appWindow,
      slot: 1,
      windowId: 42,
      epoch: 7,
    );
    const screen = WindowViewportState(
      viewportId: 'display:1',
      kind: ViewportKind.display,
      slot: 1,
      displayId: 'D',
      epoch: 8,
    );
    expect(viewportInput(app, {'kind': 'key'}), {
      'kind': 'key',
      'targetWindow': 42,
      'windowEpoch': 7,
    });
    expect(viewportInput(screen, {'kind': 'move', 'x': .5}), {
      'kind': 'move',
      'x': .5,
      'targetDisplay': 'D',
      'multiScreenEpoch': 8,
    });
    expect(viewportInput(screen, {'kind': 'release'}), {'kind': 'release'});
    expect(viewportInput(app.copyWith(windowId: 0), {'kind': 'key'}), isNull);
  });
  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets(
      '$platform secondary view uses slot texture, shared state and local window commands',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        });
        final session = SessionCoordinator(deviceName: 'Office');
        addTearDown(session.dispose);
        session.multiScreen.updateDisplays({'a': 'A', 'b': 'B'}, 'a');
        session.multiScreen.available = true;
        session.multiScreen.mode = MultiScreenMode.split;
        session.multiScreen.layout.separate();
        session.multiScreen.receive({
          'kind': 'multiscreen-state',
          'multiscreen': {
            'available': true,
            'epoch': 2,
            'tiles': [
              {
                'id': 'a',
                'slot': 0,
                'x': 0,
                'y': 0,
                'width': 1920,
                'height': 1080,
              },
              {
                'id': 'b',
                'slot': 1,
                'x': 1920,
                'y': 0,
                'width': 1920,
                'height': 1080,
              },
            ],
          },
          'textures': {'1': 21},
        });
        const channel = MethodChannel('openremote_native/viewport/17');
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'state') {
            return {
              'app': false,
              'slot': 1,
              if (platform == TargetPlatform.linux) 'texture': 77,
            };
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await tester.pumpWidget(
          SessionEngineView(
            coordinator: session,
            channel: channel,
            theme: ORTheme.build(brightness: Brightness.light),
            locale: const Locale('en'),
            profile: ORPlatformProfile.detect(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<Texture>(find.byType(Texture)).textureId,
          platform == TargetPlatform.linux ? 77 : 21,
        );
        expect(
          tester.widget<SessionToolbar>(find.byType(SessionToolbar)).height,
          46,
        );
        final shell = tester.widget<SessionWindowShell>(
          find.byType(SessionWindowShell),
        );
        expect(shell.client.shared, same(session.sharedState));
        expect(shell.client.viewport.value.displayId, 'b');
        await tester.sendKeyEvent(LogicalKeyboardKey.f11);
        expect(calls, contains('full'));
        if (platform == TargetPlatform.windows) {
          expect(calls, contains('picture'));
          shell.onMenuMountedChanged!(true);
          await tester.pump();
          expect(calls.last, 'texture');
          shell.onMenuMountedChanged!(false);
          await tester.pump();
          expect(calls.last, 'picture');
        }
        await shell.client.detach(reason: 'docked_to_main');
        expect(calls.last, 'close');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
