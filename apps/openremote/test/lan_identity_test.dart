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

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/lan_identity.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('openremote_native/remote');
  const id = '0123456789abcdef0123456789abcdef';
  late SharedPreferences prefs;
  final calls = <MethodCall>[];
  final store = <String, String>{};
  bool locked = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    calls.clear();
    store.clear();
    locked = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          final key =
              '${(call.arguments as Map)['purpose']}:${(call.arguments as Map)['slot']}';
          if (locked) return call.method == 'unlockVaultRead' ? null : false;
          switch (call.method) {
            case 'unlockVaultRead':
              return store[key];
            case 'unlockVaultWrite':
              store[key] = (call.arguments as Map)['secret'] as String;
              return true;
            default:
              throw StateError(call.method);
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'an unpaired Mac never requests an unlock credential on startup',
    () async {
      final key = LanIdentity(prefs, id, macOS: true);
      final seed = await key.load(hasPairs: false);
      expect(seed, matches(r'^[a-f0-9]{64}$'));
      expect(await key.load(hasPairs: false), seed);
      expect(calls, isEmpty);
      expect(prefs.getKeys(), isEmpty);
      await key.confirm();
      await key.confirm();
      expect(calls.single.method, 'unlockVaultWrite');
      expect((calls.single.arguments as Map)['purpose'], 'lan');
      expect(prefs.getString(prefs.getKeys().single), isNot(seed));
      final next = LanIdentity(prefs, id, macOS: true);
      expect(await next.load(hasPairs: true), seed);
      expect(calls.last.method, 'unlockVaultRead');
      locked = true;
      await expectLater(
        next.load(hasPairs: true),
        throwsA(isA<LanIdentityUnavailable>()),
      );
      expect(store.values.single, seed);
      expect(calls.last.method, 'unlockVaultRead');
    },
  );

  test('declined vault storage prevents approval and permits retry', () async {
    final key = LanIdentity(prefs, id, macOS: true);
    final seed = await key.load(hasPairs: false);
    locked = true;
    await expectLater(key.confirm(), throwsA(isA<LanIdentityUnavailable>()));
    expect(prefs.getKeys(), isEmpty);
    locked = false;
    await key.confirm();
    expect(store.values.single, seed);
  });

  test('legacy paired identities are read without replacement', () async {
    final existing = LanIdentity(prefs, id, macOS: true);
    await expectLater(
      existing.load(hasPairs: true),
      throwsA(isA<LanIdentityUnavailable>()),
    );
    expect(calls.single.method, 'unlockVaultRead');
    final seed = 'e' * 64;
    store['null:01234567-89ab-cdef-0123-456789abcdef'] = seed;
    expect(await existing.load(hasPairs: true), seed);
    expect(store, hasLength(1));
  });

  test(
    'non-Mac installations retain their existing native vault slot',
    () async {
      final key = LanIdentity(prefs, id, macOS: false);
      final seed = await key.load(hasPairs: false);
      await key.confirm();
      expect(store['null:01234567-89ab-cdef-0123-456789abcdef'], seed);
      expect(prefs.getKeys(), isEmpty);
      expect(await key.load(hasPairs: true), seed);
    },
  );
}
