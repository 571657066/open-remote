// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/session/session_windows.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

class _RecordingViewer implements ORRemoteViewer {
  final commands = <Map<String, Object?>>[];

  @override
  bool get unifiedDetachedWindows => false;

  @override
  void windowCommand(Map<String, Object?> command) => commands.add(command);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('tracks availability, window list, icons, multi-window streams, and merged stats', () {
    final viewer = _RecordingViewer();
    final state = SessionWindows(desktop: true)..bind(viewer);
    expect(state.available, isFalse);

    expect(
      state.receive({
        'kind': 'window-state',
        'available': true,
        'maxSlots': 3,
        'streams': const <Object?>[],
      }),
      isTrue,
    );
    expect(state.available, isTrue);
    expect(state.maxSlots, 3);

    final reqId = state.requestList();
    expect(reqId, isNotNull);
    expect(state.loading, isTrue);
    expect(viewer.commands.last['kind'], 'window-list-request');

    expect(
      state.receive({
        'kind': 'window-list',
        'id': reqId,
        'windows': [
          {
            'windowId': 1001,
            'pid': 42,
            'appName': 'Notepad',
            'title': 'Untitled - Notepad',
            'width': 900,
            'height': 620,
            'scale': 1.0,
            'minimized': false,
            'iconKey': 'pid_42',
          },
          {
            'windowId': 1002,
            'pid': 99,
            'appName': 'File Explorer',
            'title': 'Documents',
            'width': 1100,
            'height': 700,
            'scale': 1.0,
            'minimized': true,
            'iconKey': 'pid_99',
          },
        ],
      }),
      isTrue,
    );
    expect(state.loading, isFalse);
    expect(state.windows.length, 2);
    expect(state.windows[0].appName, 'Notepad');
    expect(state.windows[1].minimized, isTrue);

    expect(
      state.receive({
        'kind': 'window-icons',
        'id': reqId,
        'icons': {'pid_42': base64Encode([1, 2, 3, 4])},
      }),
      isTrue,
    );
    expect(state.icons['pid_42'], [1, 2, 3, 4]);

    state.openWindow(1001);
    expect(viewer.commands.last, {'kind': 'window-open', 'windowId': 1001});

    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 3,
      'streams': [
        {
          'slot': 1,
          'epoch': 1,
          'windowId': 1001,
          'pid': 42,
          'appName': 'Notepad',
          'title': 'Untitled - Notepad',
          'width': 900,
          'height': 620,
          'scale': 1.0,
          'minimized': false,
          'state': 'streaming',
          'encoder': 'H.264',
          'capture': 'WGC Window',
        },
        {
          'slot': 2,
          'epoch': 2,
          'windowId': 1002,
          'pid': 99,
          'appName': 'File Explorer',
          'title': 'Documents',
          'width': 1100,
          'height': 700,
          'scale': 1.0,
          'minimized': false,
          'state': 'streaming',
          'encoder': 'H.264',
          'capture': 'WGC Window',
        },
      ],
    });
    expect(state.streams.length, 2);
    expect(state.streamForWindow(1001)?.slot, 1);
    expect(state.streamForSlot(2)?.appName, 'File Explorer');

    state.receive({
      'kind': 'window-stats',
      'stats': [
        {
          'slot': 1,
          'windowId': 1001,
          'sentFps': 29.5,
          'sentBps': 2400000,
          'captureMs': 1.2,
          'encodeMs': 2.4,
          'encoder': 'H.264',
          'capture': 'WGC Window',
        },
      ],
    });
    state.receive({
      'kind': 'window-local-stats',
      'slot': 1,
      'epoch': 1,
      'windowId': 1001,
      'decodeMs': 1.8,
      'outputFps': 29.0,
      'frameLatencyMs': 18.5,
    });
    final s1 = state.stats[1]!;
    expect(s1.sentFps, 29.5);
    expect(s1.outputFps, 29.0);
    expect(s1.frameLatencyMs, 18.5);
    expect(s1.decodeMs, 1.8);

    // Closing slot 1 prunes its stats while keeping slot 2.
    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 3,
      'streams': [
        {
          'slot': 2,
          'epoch': 2,
          'windowId': 1002,
          'pid': 99,
          'appName': 'File Explorer',
          'title': 'Documents',
          'width': 1100,
          'height': 700,
          'scale': 1.0,
          'minimized': false,
          'state': 'streaming',
          'encoder': 'H.264',
          'capture': 'WGC Window',
        },
      ],
    });
    expect(state.streams.length, 1);
    expect(state.stats.containsKey(1), isFalse);
    state.dispose();
  });

  testWidgets('remote window picker dialog lists windows and opens selected window', (tester) async {
    final viewer = _RecordingViewer();
    final state = SessionWindows(desktop: true)..bind(viewer);
    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 3,
      'streams': const <Object?>[],
    });
    state.receive({
      'kind': 'window-list',
      'windows': [
        {
          'windowId': 2001,
          'pid': 10,
          'appName': 'Terminal',
          'title': 'zsh — 80×24',
          'width': 720,
          'height': 480,
          'scale': 2.0,
          'minimized': false,
          'iconKey': '',
        },
        {
          'windowId': 2002,
          'pid': 11,
          'appName': 'Safari',
          'title': 'Start Page',
          'width': 1200,
          'height': 800,
          'scale': 2.0,
          'minimized': true,
          'iconKey': '',
        },
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.dark),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRemoteWindowPickerDialog(context, state),
              child: const Text('launch'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('launch'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('选择远端窗口'), findsOneWidget);
    expect(find.text('Terminal'), findsOneWidget);
    expect(find.text('Safari'), findsOneWidget);
    expect(find.text('已最小化'), findsOneWidget);

    await tester.tap(find.text('打开').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      viewer.commands.any((c) => c['kind'] == 'window-open' && c['windowId'] == 2001),
      isTrue,
    );
    state.dispose();
  });

  test('desktop session keeps the screen flowing while opening and focusing an app', () {
    final viewer = _RecordingViewer();
    final state = SessionWindows(desktop: true, autoPauseMain: false)..bind(viewer);
    addTearDown(state.dispose);
    state.receive({
      'kind': 'window-state', 'available': true, 'mainPaused': false,
      'streams': [
        {'slot': 1, 'epoch': 2, 'windowId': 9, 'appName': 'Editor',
         'title': 'Notes', 'width': 800, 'height': 600, 'state': 'streaming'},
      ],
    });
    expect(state.streamForSlot(1)?.windowId, 9);
    state.focusWindow(1, 2);
    expect(viewer.commands.last['kind'], 'window-focus');
    expect(viewer.commands.where((c) => c['kind'] == 'window-main-pause'), isEmpty);
  });

  test('supports 8 slots, auto-pauses main video, tracks GPU decoder tag, and auto-restores after reconnect', () {
    final viewer1 = _RecordingViewer();
    final state = SessionWindows(desktop: true)..bind(viewer1);

    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 6,
      'codec': 'h265',
      'mainPaused': false,
      'streams': [
        for (var i = 1; i <= 4; i++)
          {
            'slot': i,
            'epoch': i,
            'windowId': 1000 + i,
            'pid': 50 + i,
            'appName': 'App$i',
            'title': 'Doc $i',
            'width': 800,
            'height': 600,
            'canvasWidth': i == 1 ? 920 : 800,
            'canvasHeight': 600,
            'contentX': i == 1 ? 40 : 0,
            'contentY': 0,
            'scale': 1.0,
            'minimized': false,
            'state': 'streaming',
            'codec': 'h265',
            'encoder': 'H.265 · AMD (GPU)',
            'capture': 'WGC Window (GPU)',
          },
      ],
    });

    expect(state.maxSlots, 6);
    expect(state.negotiatedCodec, 'h265');
    expect(state.streams.length, 4);
    expect(state.streamForSlot(4)?.windowId, 1004);
    expect(state.streamForSlot(1)?.canvasWidth, 920);
    expect(
      viewer1.commands,
      contains(equals({'kind': 'window-main-pause', 'paused': true})),
    );

    state.receive({
      'kind': 'window-local-stats',
      'slot': 4,
      'epoch': 4,
      'windowId': 1004,
      'decodeMs': 1.5,
      'receiveFps': 65,
      'decodeFps': 63.5,
      'outputFps': 59.0,
      'frameLatencyMs': 11.2,
      'decoder': 'H.265 · D3D11 (GPU)',
    });
    expect(state.stats[4]?.decoder, 'H.265 · D3D11 (GPU)');

    state.receive({
      'kind': 'window-stats',
      'stats': [
        {'slot': 4, 'captureFps': 90, 'encodeFps': 80.5, 'fps': 70},
      ],
    });
    final rates = state.stats[4]!.toJson();
    expect([for (final key in ['captureFps', 'encodeFps', 'sentFps', 'receiveFps', 'decodeFps', 'outputFps']) rates[key]],
        [90, 80.5, 70, 65, 63.5, 59]);
    // DataChannel can close before the viewer unbinds.
    state.receive({'kind': 'window-state', 'available': false, 'streams': const <Object?>[]});
    // Disconnect and bind a new viewer -> auto-restores remembered windows.
    state.bind(null);
    final viewer2 = _RecordingViewer();
    state.bind(viewer2, waitForMainFrame: true);
    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 6,
      'codec': 'h265',
      'streams': const <Object?>[],
    });
    expect(viewer2.commands, isEmpty);
    state.receive({'kind': 'window-list', 'windows': const <Object?>[]});
    state.mainFrameReady();
    state.mainFrameReady();
    expect(viewer2.commands, hasLength(1));
    expect(viewer2.commands.last['kind'], 'window-list-request');
    state.receive({
      'kind': 'window-list',
      'windows': [
        {
          'windowId': 1001,
          'pid': 51,
          'appName': 'App1',
          'title': 'Doc 1',
          'width': 800,
          'height': 600,
          'scale': 1.0,
          'minimized': false,
          'iconKey': '',
        },
        {
          'windowId': 9999,
          'pid': 54,
          'appName': 'App4',
          'title': 'Doc 4',
          'width': 800,
          'height': 600,
          'scale': 1.0,
          'minimized': false,
          'iconKey': '',
        },
      ],
    });
    expect(
      viewer2.commands,
      contains(equals({'kind': 'window-open', 'windowId': 1001})),
    );
    expect(
      viewer2.commands,
      contains(equals({'kind': 'window-open', 'windowId': 9999})),
    );
    state.dispose();
  });

  test('mobile single-window mode tracks textures and closes prior slot when switching', () {
    final viewer = _RecordingViewer();
    final state = SessionWindows(desktop: false)..bind(viewer);
    state.receive({
      'kind': 'window-state',
      'available': true,
      'maxSlots': 8,
      'streams': [
        {
          'slot': 1,
          'epoch': 1,
          'windowId': 5001,
          'pid': 10,
          'appName': 'Terminal',
          'title': 'zsh',
          'width': 900,
          'height': 600,
          'scale': 2.0,
          'minimized': false,
          'state': 'streaming',
          'encoder': 'H.265 · VideoToolbox',
          'capture': 'ScreenCaptureKit Window (GPU)',
        },
      ],
      'textures': {'1': 42},
    });
    expect(state.available, isTrue);
    expect(state.activeMobileStream?.windowId, 5001);
    expect(state.activeMobileTextureId, 42);

    state.openWindow(5002);
    expect(
      viewer.commands,
      contains(equals({'kind': 'window-close', 'slot': 1, 'epoch': 1})),
    );
    expect(viewer.commands.last, {'kind': 'window-open', 'windowId': 5002});
    state.dispose();
  });

  test('caches decoded app icons across reconnects and sends knownIcons', () {
    final viewer1 = _RecordingViewer();
    final state = SessionWindows(desktop: false)..bind(viewer1);
    state.requestList();
    expect(viewer1.commands.last.containsKey('knownIcons'), isFalse);

    state.receive({
      'kind': 'window-icons',
      'icons': {
        'b_com.apple.Safari': base64Encode([10, 20, 30]),
      },
    });
    expect(state.icons['b_com.apple.Safari'], [10, 20, 30]);

    // Second request includes cached icon keys so the host skips retransmitting.
    state.requestList();
    expect(viewer1.commands.last['knownIcons'], ['b_com.apple.Safari']);

    // Rebinding after transient reconnect preserves cached icons.
    state.bind(null);
    final viewer2 = _RecordingViewer();
    state.bind(viewer2);
    state.requestList();
    expect(viewer2.commands.last['knownIcons'], ['b_com.apple.Safari']);

    state.clearIcons();
    state.requestList();
    expect(viewer2.commands.last.containsKey('knownIcons'), isFalse);
    state.dispose();
  });
}
