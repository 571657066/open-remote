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
  for (final supported in [true, false]) {
    test('LAN busy status requires server negotiation ($supported)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      final updates = <Map>[];
      final ready = Completer<void>(), resumed = Completer<void>();
      final finished = Completer<void>();
      var connections = 0;
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final msg = jsonDecode(raw as String) as Map;
          if (msg['kind'] == 'register') {
            expect(msg.containsKey('lanBusy'), isFalse);
            connections++;
            socket.add(
              jsonEncode({
                'kind': 'ready',
                if (supported) 'lanBusySupported': true,
              }),
            );
          } else {
            updates.add(msg);
            if (updates.length == 1) ready.complete();
            if (updates.length == 2) resumed.complete();
            if (updates.length == 3) finished.complete();
          }
        });
      });
      final client = OpenRemoteClient()
        ..device = LocalDevice(id: 'a' * 32, name: 'Mac', platform: 'macos')
        ..setServer(origin);
      addTearDown(client.close);
      expect(
        client.restoreSession(
          StoredSession(
            server: origin,
            token: 'c' * 64,
            user: 'lan@example.test',
            expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 90,
          ),
        ),
        isTrue,
      );
      client.startPresence(
        onState: (online) {
          if (online && !supported && connections == 1) ready.complete();
          if (online && !supported && connections == 2) resumed.complete();
        },
      );
      client.setLanBusy(true);
      await ready.future.timeout(const Duration(seconds: 3));
      client.reconnectPresence();
      await resumed.future.timeout(const Duration(seconds: 3));
      client.setLanBusy(false);
      if (supported) {
        await finished.future.timeout(const Duration(seconds: 3));
        expect(updates, [
          for (final busy in [true, true, false])
            {'kind': 'lan-busy', 'lanBusy': busy},
        ]);
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(updates, isEmpty);
      }
    });
  }
}
