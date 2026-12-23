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
    'presence forwards a desktop catalog and caches pins by device version',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      final token = 'a' * 64, deviceId = 'b' * 32, remoteId = 'c' * 32;
      final uploaded = Completer<Object?>();
      var pinRequests = 0;

      server.listen((request) async {
        expect(request.headers.value('Authorization'), 'Bearer $token');
        switch (request.uri.path) {
          case '/api/account/presence':
            final socket = await WebSocketTransformer.upgrade(request);
            socket.listen((message) {
              final registration = jsonDecode(message as String) as Map;
              expect(registration['kind'], 'register');
              expect((registration['device'] as Map)['id'], deviceId);
              socket.add(jsonEncode({'kind': 'ready'}));
              socket.add(
                jsonEncode({'kind': 'list-apps', 'requestId': 'scan-request'}),
              );
            });
          case final path
              when path == '/api/account/devices/$deviceId/apps/catalog':
            expect(request.method, 'POST');
            uploaded.complete(
              jsonDecode(await utf8.decoder.bind(request).join()),
            );
            request.response.statusCode = HttpStatus.noContent;
            await request.response.close();
          case final path
              when path == '/api/account/devices/$remoteId/apps':
            expect(request.method, 'GET');
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'apps': [
                  {
                    'appId': 'mac:0123456789abcdef',
                    'name': request.uri.query == 'refresh=1' ? 'Fresh' : 'Cached',
                  },
                ],
              }),
            );
            await request.response.close();
          case final path
              when path == '/api/account/devices/$remoteId/quick-launch':
            final version = 'v${++pinRequests}';
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'version': version,
                'items': [
                  {'appId': 'win:0123456789abcdef', 'name': 'Demo Tool'},
                ],
              }),
            );
            await request.response.close();
          default:
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
        }
      });

      final client = OpenRemoteClient()
        ..device = LocalDevice(id: deviceId, name: 'Mac', platform: 'macos')
        ..setServer(origin);
      addTearDown(client.close);
      expect(
        client.restoreSession(
          StoredSession(
            server: origin,
            token: token,
            user: 'user@example.com',
            expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 60,
          ),
        ),
        isTrue,
      );
      client.startPresence(
        onListApps: () async => const [
          QuickLaunchApp('mac:0123456789abcdef', 'Calculator'),
        ],
      );
      expect(await uploaded.future.timeout(const Duration(seconds: 5)), {
        'requestId': 'scan-request',
        'apps': [
          {'appId': 'mac:0123456789abcdef', 'name': 'Calculator'},
        ],
      });

      final first = await client.quickLaunchApps(remoteId);
      expect(first.items.single.name, 'Demo Tool');
      expect(
        await client.quickLaunchApps(remoteId, version: 'v1'),
        same(first),
      );
      expect(
        (await client.quickLaunchApps(remoteId, version: 'v2')).version,
        'v2',
      );
      expect(pinRequests, 2);

      final cachedApps = await client.appCatalog(remoteId);
      expect(cachedApps.single.name, 'Cached');
      final freshApps = await client.appCatalog(remoteId, refresh: true);
      expect(freshApps.single.name, 'Fresh');
    },
  );
}
