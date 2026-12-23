// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:openremote_client/openremote_client.dart';
import 'package:test/test.dart';

void main() {
  test(
    'route change replaces only the old registration and keeps callbacks',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      final id = 'a' * 32;
      final registrations = <Map>[];
      final ready = Completer<void>();
      final refreshed = Completer<void>();
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final msg = jsonDecode(raw as String) as Map;
          if (msg['kind'] != 'register') return;
          registrations.add(msg);
          socket.add('{"kind":"ready"}');
          if (registrations.length == 2) socket.add('{"kind":"devices"}');
        });
      });
      final client = OpenRemoteClient()
        ..device = LocalDevice(id: id, name: 'Test phone', platform: 'android')
        ..setServer(origin);
      addTearDown(client.close);
      expect(
        client.restoreSession(
          StoredSession(
            server: origin,
            token: 'c' * 64,
            user: 'test@example.com',
            expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60,
          ),
        ),
        isTrue,
      );
      final states = <bool>[];
      client.startPresence(
        onState: (online) {
          states.add(online);
          if (online && !ready.isCompleted) ready.complete();
        },
        onDevicesChanged: () => refreshed.complete(),
      );
      await ready.future.timeout(const Duration(seconds: 3));
      client.reconnectPresence();
      await refreshed.future.timeout(const Duration(seconds: 3));
      expect(states, [true, true]);
      expect(registrations.first['replacePresence'], isNull);
      expect(registrations.last['replacePresence'], true);
      expect(registrations.last['device'], registrations.first['device']);
    },
  );
}
