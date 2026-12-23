// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_unlock.dart';
import 'package:openremote_app/strings.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The preferences plugin's in-memory implementation is its public test double.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'only a successful host test stores the credential and deletion removes it',
    () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      const channel = MethodChannel('openremote_native/remote');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const target = RemoteTarget(
        server: 'https://test.example.com',
        token: 'fixture',
        source: 'controller',
        target: 'host',
        platform: 'windows',
        unlockOwner: 'test@example.com',
      );
      final unlock = SessionUnlock(
        target,
        deviceName: 'Fixture',
        strings: S.ofSystem,
      );
      addTearDown(unlock.dispose);
      const secret = '012345';
      final vault = <String, String>{};
      var testResult = 'manual';
      var testing = true;
      final testActions = <String>[];
      var unlockAttempts = 0;
      var unlockResult = 'success';
      var locked = false;
      var allowVerification = false;
      ORRemoteViewer? viewer;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map?) ?? const {};
        switch (call.method) {
          case 'viewerStart':
            return {'id': 'viewer', 'textureId': 1};
          case 'unlockVaultBiometrics':
            return true;
          case 'unlockVaultWrite':
            expect(testResult, 'success');
            expect(args['verify'], true);
            vault[args['slot'] as String] = args['secret'] as String;
            return true;
          case 'unlockVaultRead':
            expect(args['verify'], true);
            return allowVerification ? vault[args['slot']] : null;
          case 'unlockVaultDelete':
            vault.remove(args['slot']);
            return true;
          case 'viewerQuality':
            final request = (args['command'] as Map)['unlock'] as Map;
            final action = request['action'];
            Map<String, Object?> update = {'id': request['id']};
            if (action == 'state') {
              expect(request.containsKey('secret'), false);
              update.addAll({
                'status': locked ? 'locked' : 'unlocked',
                'platform': 'windows',
                'principal': 'fixture-sid',
                'ticket': '0123456789abcdef0123456789abcdef',
              });
            } else if (testing && (action == 'test' || action == 'unlock')) {
              expect(request['secret'], secret);
              testActions.add(action as String);
              update['status'] = testResult;
              locked = testResult != 'success';
            } else if (action == 'unlock') {
              expect(request['secret'], secret);
              unlockAttempts++;
              update['status'] = unlockResult;
            }
            unlock.receive(viewer, {'kind': 'unlock-result', 'unlock': update});
            return null;
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> connect() async {
        viewer = await ORRemoteViewer.start(
          server: target.server,
          token: target.token,
          source: target.source,
          target: target.target,
        );
        unlock.bind(viewer);
        unlock.receive(viewer, const {'kind': 'unlock-ready'});
        if (unlock.busy) {
          final ready = Completer<void>();
          void onChange() {
            if (!unlock.busy && !ready.isCompleted) ready.complete();
          }

          unlock.addListener(onChange);
          try {
            await ready.future.timeout(const Duration(seconds: 2));
          } finally {
            unlock.removeListener(onChange);
          }
        }
      }

      await connect();
      await unlock.test('pin', secret, true);
      expect(unlock.status, 'manual');
      expect(vault, isEmpty);
      expect(await SharedPreferencesAsync().getAll(), isEmpty);
      expect(locked, isTrue);

      testResult = 'success';
      await unlock.test('pin', secret, true);
      expect(testActions, ['test', 'unlock']);
      expect(unlock.status, 'saved');
      expect(vault.values, [secret]);
      expect(
        (await SharedPreferencesAsync().getAll()).toString(),
        isNot(contains(secret)),
      );

      testing = false;
      locked = true;
      await connect();
      expect(unlock.status, 'verification-incomplete');
      expect(unlockAttempts, 0);

      allowVerification = true;
      await connect();
      expect(unlock.status, 'success');
      expect(unlockAttempts, 1);

      unlockResult = 'unavailable';
      await connect();
      expect(unlockAttempts, 2);
      await connect();
      expect(unlockAttempts, 2);
      expect(unlock.needsTest, true);

      unlock.bind(null);
      await unlock.remove();
      expect(vault, isEmpty);
      expect(await SharedPreferencesAsync().getAll(), isEmpty);
    },
  );
}
