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

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/pages/account_security.dart';
import 'package:openremote_app/pages/login.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _desktop = Size(1280, 820);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppState.demoMode = true;
  });

  testWidgets('password sign-in asks for the second factor, then 2FA can be turned on', (
    tester,
  ) async {
    final firstToken = 'a' * 64, secondToken = 'f' * 64;
    final ticket = 'c' * 64;
    final setupKey = 'ABCD' * 8;
    final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    var twoFactor = false;
    final codes = [for (final c in 'abcdefghij'.split('')) 'abcde-fghi$c'];
    final tokens = <String>[];
    http.Response json(Object o, [int status = 200]) => http.Response(
      jsonEncode(o),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final fake = MockClient((r) async {
      final auth = r.headers['Authorization'];
      if (auth != null) tokens.add(auth.substring(7));
      return switch (r.url.path) {
        '/api/accounts/login' => json({
          'twoFactorRequired': true,
          'ticket': ticket,
          'expires': expires,
        }),
        '/api/accounts/login/2fa' => jsonDecode(r.body)['code'] == '123456'
            ? json({'user': 'alice@example.com', 'token': firstToken, 'expires': expires})
            : json({'error': '验证码不正确', 'code': 'two_factor_invalid'}, 401),
        '/api/account/devices' => json([]),
        '/api/account' => json({
          'user': 'alice@example.com',
          'expires': expires,
          'devices': 0,
          'deviceLimit': 64,
          'twoFactor': twoFactor,
          'recoveryRemaining': twoFactor ? 10 : 0,
        }),
        '/api/account/2fa/setup' => json({
          'secret': setupKey,
          'uri': 'otpauth://totp/OpenRemote:alice%40example.com?secret=$setupKey&issuer=OpenRemote',
          'expires': expires,
        }),
        '/api/account/2fa/enable' => (() {
          twoFactor = true;
          return json({
            'recoveryCodes': codes,
            'session': {'user': 'alice@example.com', 'token': secondToken, 'expires': expires},
          });
        })(),
        _ => http.Response('', 204),
      };
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = _desktop;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(OpenRemoteApp(client: OpenRemoteClient(httpClient: fake)));
    await tester.pumpAndSettle();
    final g = AppScope.of(tester.element(find.byType(ORSidebar)));
    await tester.runAsync(() => g.setServer('relay.example.com', save: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即登录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'right');
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(LoginForm), matching: find.text('登录')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    // The second factor dialog; a wrong code shows the server's message.
    expect(find.byType(TwoFactorSignInDialog), findsOneWidget);
    expect(g.loggedIn, isFalse);
    final codeField = find.descendant(of: find.byType(TwoFactorSignInDialog), matching: find.byType(TextField));
    await tester.enterText(codeField, '000000');
    await tester.tap(find.text('验证'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('验证码不正确'), findsOneWidget);
    expect(g.loggedIn, isFalse);
    expect(g.client.session, isNull);
    expect(tokens, isEmpty);
    // Switching to a recovery code changes the hint.
    await tester.tap(find.text('改用恢复码'));
    await tester.pumpAndSettle();
    expect(find.textContaining('恢复码'), findsWidgets);
    await tester.tap(find.text('改用验证码'));
    await tester.pumpAndSettle();
    await tester.enterText(codeField, '123456');
    await tester.tap(find.text('验证'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(TwoFactorSignInDialog), findsNothing);
    expect(g.loggedIn, isTrue);
    expect(g.client.session?.token, firstToken);

    // Account security from the account popover.
    await tester.tap(find.byTooltip('账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号与安全'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('未开启'), findsOneWidget);
    await tester.tap(find.text('开启两步验证'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ORQrPlaceholder>(find.byType(ORQrPlaceholder)).data,
      startsWith('otpauth://totp/'),
    );
    expect(find.text(List.filled(8, 'ABCD').join(' ')), findsOneWidget);
    final setupField = find.descendant(
      of: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_EnableTwoFactorDialog'),
      matching: find.byType(TextField),
    );
    await tester.enterText(setupField, '654321');
    await tester.tap(find.text('确认开启'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byType(RecoveryCodesDialog), findsOneWidget);
    expect(find.text(codes.first), findsOneWidget);
    // The server's new session replaces the old token.
    expect(g.client.session?.token, secondToken);
    await tester.tap(find.text('我已保存'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('已开启'), findsOneWidget);
    expect(find.text('剩余 10 个恢复码'), findsOneWidget);
    expect(tokens.last, secondToken);
    expect(tester.takeException(), isNull);
  });
}
