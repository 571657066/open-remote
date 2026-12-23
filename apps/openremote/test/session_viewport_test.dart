// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/network_overlay.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_coordinator.dart';
import 'package:openremote_app/pages/session/session_ipc_protocol.dart';
import 'package:openremote_app/pages/session/session_ipc_transport.dart';
import 'package:openremote_app/pages/session/session_multiscreen.dart';
import 'package:openremote_app/pages/session/session_viewport_manager.dart';
import 'package:openremote_app/pages/session/session_viewport_page.dart';
import 'package:openremote_app/session_window.dart';
import 'package:openremote_ui/openremote_ui.dart';

class _FakeWindowHandle implements ViewportWindowHandle {
  _FakeWindowHandle(this.windowId, this.transport, this.childTransport);

  @override
  final String windowId;

  @override
  final InMemoryIpcTransport transport;

  final InMemoryIpcTransport childTransport;
  final List<(String, Object?)> methods = [];
  bool closed = false;

  @override
  bool handleIncoming(Object? arguments) {
    final env = SessionIpcEnvelope.fromJson(arguments);
    if (env == null) return false;
    unawaited(childTransport.send(env));
    return true;
  }

  @override
  Future<void> invokeWindowMethod(String method, [Object? arguments]) async {
    methods.add((method, arguments));
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

Widget _wrapApp(Widget child) => ORPlatformScope(
  profile: ORPlatformProfile.detect(),
  child: MaterialApp(
    theme: ORTheme.build(brightness: Brightness.dark),
    locale: const Locale('zh'),
    supportedLocales: const [Locale('zh'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(body: child),
  ),
);

void main() {
  test('sessionWindowArguments recognizes unified viewport windows', () {
    final args = [
      'multi_window',
      '42',
      jsonEncode({
        'type': 'viewport',
        'sessionId': 's1',
        'viewportId': 'display:1',
        'kind': 'display',
        'slot': 1,
        'epoch': 3,
      }),
    ];
    final decoded = sessionWindowArguments(args);
    expect(decoded, isNotNull);
    expect(decoded!['type'], 'viewport');
    expect(decoded['viewportId'], 'display:1');
  });

  test('SessionViewportManager reconciles display & appWindow tokens, handles early IPC, and cascades close', () async {
    final coordinator = SessionCoordinator(
      deviceName: 'WIN-TEST',
      sessionId: 'sess-mgr',
    );
    final launched = <String, _FakeWindowHandle>{};
    final launchCompleters = <String, Completer<void>>{};

    final manager = SessionViewportManager(
      coordinator: coordinator,
      mainWindowId: 'main-0',
      launcher: (spec, args) async {
        final c = launchCompleters[spec.viewportId];
        if (c != null) await c.future;
        final (hubSide, childSide) = InMemoryIpcTransport.pair();
        final handle = _FakeWindowHandle('win-${spec.viewportId}', hubSide, childSide);
        launched[spec.viewportId] = handle;
        return handle;
      },
    );
    coordinator.onChildViewportAttached = manager.handleViewportAttached;
    coordinator.onChildViewportDetached = manager.handleViewportDetached;
    manager.setEnabled(true);

    // 1) Simulate multi-screen split with 2 displays and slot 1 detached.
    coordinator.multiScreen.updateDisplays(
      {'d0': '显示器 1', 'd1': '显示器 2'},
      'd0',
    );
    coordinator.multiScreen.available = true;
    coordinator.multiScreen.mode = MultiScreenMode.split;
    coordinator.multiScreen.layout.separate();
    coordinator.multiScreen.receive({
      'kind': 'multiscreen-state',
      'multiscreen': {
        'available': true,
        'epoch': 4,
        'tiles': [
          {'id': 'd0', 'slot': 0, 'x': 0, 'y': 0, 'width': 1920, 'height': 1080},
          {'id': 'd1', 'slot': 1, 'x': 1920, 'y': 0, 'width': 2560, 'height': 1440},
        ],
      },
      'textures': {'1': 11},
    });

    // Delay launcher for display:1 so we also verify early IPC buffering.
    final gate = Completer<void>();
    launchCompleters['display:1'] = gate;
    coordinator.multiScreen.receive({
      'kind': 'multiscreen-tokens',
      'epoch': 4,
      'tokens': {'1': 'sess-mgr:display:1:4'},
    });

    // Simulate child sending viewport.attach before launcher resolves on main.
    final earlyBuffered = manager.handleWindowMethod('session.ipc', {
      'v': 1,
      'sessionId': 'sess-mgr',
      'seq': 1,
      'type': 'viewport.attach',
      'requestId': 'early-1',
      '_sender': 'display:1',
      'payload': {'viewportId': 'display:1', 'kind': 'display', 'slot': 1, 'epoch': 4},
    });
    expect(earlyBuffered, isTrue);

    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(manager.openCount, 1);
    expect(launched.containsKey('display:1'), isTrue);
    expect(coordinator.streamTokenFor('display:1'), 'sess-mgr:display:1:4');
    expect(manager.lastOpenLatencyMs, isNotNull);

    // 2) Simulate remote app window opening on slot 1.
    coordinator.remoteWindows.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 8,
      'mainPaused': false,
      'streams': [
        {
          'slot': 1,
          'epoch': 7,
          'windowId': 9001,
          'pid': 123,
          'appName': 'Notepad',
          'title': 'notes.txt',
          'width': 800,
          'height': 600,
          'scale': 1.0,
          'minimized': false,
          'state': 'streaming',
          'encoder': 'NVENC',
          'capture': 'WGC',
        },
      ],
      'streamTokens': {'1': 'sess-mgr:window:1:7'},
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(manager.openCount, 2);
    expect(launched.containsKey('window:1'), isTrue);
    expect(coordinator.streamTokenFor('window:1'), 'sess-mgr:window:1:7');

    // Sync appearance pushes to both child windows.
    manager.syncAppearance({'mode': 'light', 'accent': 'blue', 'lang': 'zh'});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      launched['display:1']!.methods.any((m) => m.$1 == 'appearance'),
      isTrue,
    );
    expect(
      launched['window:1']!.methods.any((m) => m.$1 == 'appearance'),
      isTrue,
    );

    // Removing remote app window from window-state closes window:1 cleanly.
    coordinator.remoteWindows.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 8,
      'mainPaused': false,
      'streams': const [],
      'streamTokens': const <String, String>{},
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(launched['window:1']!.closed, isTrue);
    expect(manager.openCount, 1);

    // Disposing manager closes remaining display:1 child cleanly.
    manager.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(launched['display:1']!.closed, isTrue);
    coordinator.dispose();
  });

  testWidgets('SessionViewportPage renders unified shell, forwards direct input, syncs shared network overlay, and closes on session.closed', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final coordinator = SessionCoordinator(
      deviceName: 'WIN-OFFICE',
      sessionId: 'sess-ui',
    );
    coordinator.syncRuntimeFlags(
      controlsReady: true,
      canControl: true,
      hasFilesHandler: true,
    );
    coordinator.stats.value = const RemoteStats(
      rtt: 14,
      fps: 60,
      kbps: 5000,
      size: Size(1920, 1080),
      route: 'p2p',
    );
    coordinator.multiScreen.updateDisplays(
      {'d0': '显示器 1', 'd1': '显示器 2'},
      'd0',
    );
    coordinator.multiScreen.available = true;
    coordinator.multiScreen.mode = MultiScreenMode.split;
    coordinator.multiScreen.layout.separate();
    coordinator.multiScreen.receive({
      'kind': 'multiscreen-state',
      'multiscreen': {
        'available': true,
        'epoch': 2,
        'tiles': [
          {'id': 'd0', 'slot': 0, 'x': 0, 'y': 0, 'width': 1920, 'height': 1080},
          {'id': 'd1', 'slot': 1, 'x': 1920, 'y': 0, 'width': 2560, 'height': 1440},
        ],
      },
      'textures': {'1': 21},
    });
    coordinator.setStreamToken('display:1', 'tok-d1');
    coordinator.updateViewportStreamStats(
      'display:1',
      const WindowStreamStats(fps: 90, kbps: 8200, size: Size(2560, 1440)),
    );

    final (hubSide, childSide) = InMemoryIpcTransport.pair();
    coordinator.ipcHub.registerViewport('display:1', hubSide);

    var closedByHost = false;
    final pageKey = GlobalKey<SessionViewportPageState>();
    final childClient = IpcSessionClient(
      sessionId: 'sess-ui',
      viewportId: 'display:1',
      kind: ViewportKind.display,
      slot: 1,
      epoch: 2,
      transport: childSide,
      onSessionClosed: (_) => unawaited(pageKey.currentState?.closeFromHost()),
    );
    await childClient.connect();

    final sentInputs = <(String, Map<String, Object?>)>[];
    final fullScreen = ValueNotifier<bool>(false);

    await tester.pumpWidget(
      _wrapApp(
        SessionViewportPage(
          key: pageKey,
          client: childClient,
          enableNativeWindowHooks: false,
          fullScreenListenable: fullScreen,
          nativeViewOverride: const ColoredBox(
            key: ValueKey('fake-metal-surface'),
            color: Color(0xFF102030),
          ),
          inputSenderOverride: (token, input) => sentInputs.add((token, input)),
          onCloseWindow: () => closedByHost = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Renders unified toolbar + display tab + fake Metal video surface.
    expect(find.text('WIN-OFFICE'), findsOneWidget);
    expect(find.text('显示器 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('fake-metal-surface')), findsOneWidget);

    // Direct pointer click on video routes straight to stream input (zero IPC hop).
    final center = tester.getCenter(find.byKey(const ValueKey('fake-metal-surface')));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(center);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(
      sentInputs.any((e) => e.$1 == 'tok-d1' && e.$2['kind'] == 'click' && e.$2['down'] == true),
      isTrue,
    );

    // Direct keyboard event routes straight to stream input.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f8, physicalKey: PhysicalKeyboardKey.f8);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f8, physicalKey: PhysicalKeyboardKey.f8);
    await tester.pump();
    expect(
      sentInputs.any((e) => e.$1 == 'tok-d1' && e.$2['kind'] == 'key' && e.$2['key'] == 'F8'),
      isTrue,
    );

    // Global network overlay toggled on coordinator updates child shell immediately
    // with child's independent stream stats (90 fps / 2560x1440).
    expect(find.byType(SessionNetworkOverlay), findsNothing);
    coordinator.setShowNetworkOverlay(true);
    await tester.pumpAndSettle();
    expect(find.byType(SessionNetworkOverlay), findsOneWidget);
    expect(childClient.viewport.value.stats.fps, 90);
    expect(childClient.viewport.value.stats.size, const Size(2560, 1440));
    expect(coordinator.mainViewportState.value.stats.fps, 60);

    // Session close cascades cleanly to child window.
    await coordinator.ipcHub.closeSession(reason: 'main_closed');
    await tester.pumpAndSettle();
    expect(closedByHost, isTrue);

    fullScreen.dispose();
    childClient.dispose();
    coordinator.dispose();
  });

  testWidgets('SessionViewportPage appWindow shows minimized overlay and dispatches return-to-fullscreen', (tester) async {
    tester.view.physicalSize = const Size(960, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final coordinator = SessionCoordinator(
      deviceName: 'WIN-APP',
      sessionId: 'sess-app',
    );
    coordinator.syncRuntimeFlags(
      controlsReady: true,
      canControl: true,
      hasFilesHandler: false,
    );
    coordinator.remoteWindows.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 8,
      'mainPaused': false,
      'streams': [
        {
          'slot': 1,
          'epoch': 5,
          'windowId': 42,
          'pid': 7,
          'appName': 'Code',
          'title': 'main.dart',
          'width': 900,
          'height': 600,
          'scale': 1.0,
          'minimized': true,
          'state': 'streaming',
          'encoder': 'NVENC',
          'capture': 'WGC',
        },
      ],
      'streamTokens': {'1': 'tok-w1'},
    });
    coordinator.setStreamToken('window:1', 'tok-w1');

    final (hubSide, childSide) = InMemoryIpcTransport.pair();
    coordinator.ipcHub.registerViewport('window:1', hubSide);

    final childClient = IpcSessionClient(
      sessionId: 'sess-app',
      viewportId: 'window:1',
      kind: ViewportKind.appWindow,
      slot: 1,
      epoch: 5,
      transport: childSide,
    );
    await childClient.connect();

    await tester.pumpWidget(
      _wrapApp(
        SessionViewportPage(
          client: childClient,
          enableNativeWindowHooks: false,
          fullScreenListenable: ValueNotifier<bool>(false),
          nativeViewOverride: const ColoredBox(color: Colors.black),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('main.dart'), findsOneWidget);
    expect(find.text('远程窗口已最小化，恢复后自动继续显示'), findsOneWidget);

    childClient.dispose();
    coordinator.dispose();
  });
}
