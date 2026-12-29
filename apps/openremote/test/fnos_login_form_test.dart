// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only.

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/pages/login.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('isFnosGatewayServerAddress matches only /app/ paths', () {
    expect(isFnosGatewayServerAddress('https://enheng.shenzhuo.vip/app/openremote'), isTrue);
    expect(isFnosGatewayServerAddress('https://enheng66.fnos.net/app/openremote/'), isTrue);
    expect(isFnosGatewayServerAddress('https://relay.example.com'), isFalse);
    expect(isFnosGatewayServerAddress('http://192.168.1.10:18080'), isFalse);
    expect(isFnosGatewayServerAddress(''), isFalse);
    expect(isFnosGatewayServerAddress(null), isFalse);
  });

  testWidgets('gateway mode shows fnOS login only (no register)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fake = MockClient((request) async {
      return http.Response(
        jsonEncode({'serverVersion': '2.1.3', 'minClientVersion': '1.0.0'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final rootContext = tester.element(find.byType(Navigator).first);
    final g = AppScope.of(rootContext);
    await tester.runAsync(
      () => g.setServer('https://enheng.shenzhuo.vip/app/openremote', save: false),
    );
    await tester.pumpAndSettle();

    Navigator.of(rootContext).push(
      MaterialPageRoute<void>(builder: (_) => const LoginPage()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('fnos-username')), findsOneWidget);
    expect(find.byKey(const ValueKey('fnos-password')), findsOneWidget);
    final s = S.of(tester.element(find.byType(LoginForm)));
    expect(find.text(s.goRegister), findsNothing);
    expect(find.text(s.noAccount), findsNothing);
    expect(find.text(s.forgot), findsNothing);

    // Non-gateway address keeps classic email login.
    await tester.runAsync(() => g.setServer('https://relay.example.com', save: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fnos-username')), findsNothing);
    expect(find.text(s.goRegister), findsOneWidget);
  });
}
