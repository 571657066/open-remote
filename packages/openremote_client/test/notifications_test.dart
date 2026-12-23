// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:test/test.dart';

void main() {
  test('notifications fetches and parses server push messages', () async {
    final token = 'a' * 64;
    final client = OpenRemoteClient(
      httpClient: MockClient((request) async {
        expect(request.url.path, '/api/account/notifications');
        expect(request.headers['Authorization'], 'Bearer $token');
        return http.Response(
          jsonEncode([
            {
              'id': '0123456789abcdef',
              'category': 'update',
              'title': '维护通知',
              'body': '今晚 23:00 升级服务器',
              'url': 'https://example.com/release',
              'linkLabel': '查看详情',
              'createdAt': 1765000000,
            },
            {'id': '', 'title': 'invalid'},
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    client.setServer('http://127.0.0.1:8080');
    expect(
      client.restoreSession(
        StoredSession(
          server: 'http://127.0.0.1:8080',
          user: 'alice@example.com',
          token: token,
          expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        ),
      ),
      isTrue,
    );

    final list = await client.notifications();
    expect(list, hasLength(1));
    expect(list.first.id, '0123456789abcdef');
    expect(list.first.category, 'update');
    expect(list.first.title, '维护通知');
    expect(list.first.body, '今晚 23:00 升级服务器');
    expect(list.first.url, 'https://example.com/release');
    expect(list.first.linkLabel, '查看详情');
    expect(list.first.createdAt, 1765000000);
  });
}
