// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:openremote_app/pages/phone_session.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_clipboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('openremote_native/remote');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'remote paste waits for the matching successful clipboard write',
    () async {
      final sent = Completer<Map>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'viewerStart':
            return {'id': 'clipboard-test', 'textureId': 0};
          case 'localClipboardRead':
            return {'format': 'text/plain', 'data': 'aGVsbG8='};
          case 'viewerClipboard':
            sent.complete((call.arguments as Map)['clip'] as Map);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final viewer = await ORRemoteViewer.start(
        server: 'http://localhost',
        token: 'test',
        source: 'local',
        target: 'target',
      );
      final clipboard = SessionClipboard(viewer, active: () => true);
      addTearDown(clipboard.close);
      clipboard.onEvent(const {
        'kind': 'accepted',
        'mode': 'control',
        'clipboard': true,
      });
      clipboard.onEvent(const {'kind': 'channel', 'channel': 'clipboard-v2'});

      var pasted = false;
      final completion = clipboard.pasteToRemote(() => pasted = true);
      final command = await sent.future;
      expect(command['action'], 'write');
      expect(command['format'], 'text/plain');
      expect(pasted, isFalse);
      clipboard.onEvent({
        'kind': 'clipboard-v2',
        'richClip': {'action': 'written', 'id': 'previous-request'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(pasted, isFalse);

      clipboard.onEvent({
        'kind': 'clipboard-v2',
        'richClip': {
          'action': 'written',
          'id': command['id'],
          'revision': '22',
        },
      });
      expect(await completion, isTrue);
      expect(pasted, isTrue);
    },
  );
  testWidgets('phone syncs the clipboard only from the Security toggle', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    final requests = <Map<Object?, Object?>>[];
    final writes = <Map<Object?, Object?>>[];
    var revision = '1';
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'viewerStart':
          return {'id': 'clipboard-phone', 'textureId': 1};
        case 'localClipboardRevision':
          return revision;
        case 'localClipboardRead':
          return {'format': 'image/png', 'data': 'bG9jYWw='};
        case 'localClipboardWrite':
          writes.add(call.arguments as Map<Object?, Object?>);
          return revision = '2';
        case 'viewerClipboard':
          requests.add(call.arguments['clip'] as Map<Object?, Object?>);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ORTheme.build(brightness: Brightness.light),
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: const PhoneSessionPage(
          deviceName: 'Remote',
          remote: RemoteTarget(
            server: 'http://127.0.0.1:8080',
            token: 'test',
            source: 'source',
            target: 'target',
            mode: 'control',
          ),
        ),
      ),
    );
    await tester.pump();
    Future<void> event(Map<String, Object?> data) async {
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('viewerEvent', {'id': 'clipboard-phone', 'event': data}),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await event({'kind': 'accepted', 'mode': 'control', 'clipboard': true});
    await event({'kind': 'channel', 'channel': 'clipboard-v2'});
    await event({'kind': 'video-size', 'width': 1920, 'height': 1080});
    await tester.pump(const Duration(seconds: 1)); // let the session chrome animate in

    expect(find.text('剪贴板'), findsNothing);
    expect(requests, isEmpty);
    await tester.tap(find.text('操作'));
    await tester.pumpAndSettle();
    expect(find.text('同步剪贴板'), findsNothing);
    final panelScroll = find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .last;
    final safety = find.text('安全');
    await tester.scrollUntilVisible(safety, 150, scrollable: panelScroll);
    await tester.tap(safety);
    await tester.pumpAndSettle();
    final setting = find.text('同步剪贴板');
    await tester.scrollUntilVisible(setting, 150, scrollable: panelScroll);
    final toggle = find.descendant(
      of: find.widgetWithText(ORPressable, '同步剪贴板'),
      matching: find.byType(ORSwitch),
    );
    expect(tester.widget<ORSwitch>(toggle).value, isFalse);
    await tester.tap(setting);
    await tester.pumpAndSettle();

    expect(tester.widget<ORSwitch>(toggle).value, isTrue);
    expect(requests.single['revision'], 'baseline');
    Future<void> reply(Map<String, Object?> data) => event({
      'kind': 'clipboard-v2',
      'richClip': {'id': requests.last['id'], ...data},
    });
    await reply({'action': 'unchanged', 'revision': '20'});
    expect(writes, isEmpty);
    await tester.pump(const Duration(milliseconds: 750));
    expect(requests.last['revision'], '20');
    await reply({
      'action': 'data',
      'revision': '21',
      'format': 'image/png',
      'data': 'cmVtb3Rl',
    });
    expect(writes.single['expectedRevision'], '1');
    expect(writes.single['format'], 'image/png');

    revision = '3';
    await tester.pump(const Duration(milliseconds: 750));
    expect(requests.last['action'], 'write');
    expect(requests.last['data'], 'bG9jYWw=');
    await reply({'action': 'written', 'revision': '22'});
    await tester.pump(const Duration(milliseconds: 750));
    expect(requests.last['revision'], '22');
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(tester.widget<ORSwitch>(toggle).value, isFalse);
    final requestCount = requests.length;
    await reply({
      'action': 'data',
      'revision': '23',
      'format': 'image/png',
      'data': 'bGF0ZQ==',
    });
    await tester.pump(const Duration(seconds: 1));
    expect(writes, hasLength(1));
    expect(requests, hasLength(requestCount));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
