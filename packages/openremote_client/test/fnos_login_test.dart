// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:test/test.dart';

void main() {
  test('authenticateFnos posts to gateway fnos-login path and accepts session', () async {
    final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final client = OpenRemoteClient(
      httpClient: MockClient((r) async {
        expect(r.method, 'POST');
        expect(r.url.path, '/app/openremote/api/accounts/fnos-login');
        return http.Response(
          jsonEncode({'user': 'fnos-1000@fnos.local', 'token': 'a' * 64, 'expires': expires}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    client.setServer('https://enheng.shenzhuo.vip/app/openremote');
    final session = await client.authenticateFnos();
    expect(session.user, 'fnos-1000@fnos.local');
    expect(client.signedIn, isTrue);
    expect(client.user, 'fnos-1000@fnos.local');
  });

  test('authenticateFnos surfaces gateway error message', () async {
    final client = OpenRemoteClient(
      httpClient: MockClient((r) async {
        return http.Response(
          jsonEncode({'error': '测试错误原因'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    client.setServer('https://enheng.shenzhuo.vip/app/openremote');
    expect(
      () => client.authenticateFnos(),
      throwsA(isA<ORClientFailure>().having((e) => e.message, 'message', '测试错误原因')),
    );
  });
}
