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
import 'package:openremote_app/notifications_window.dart';
import 'package:openremote_app/session_window.dart';
import 'package:openremote_app/shell.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('message center lists notifications, opens detail with link, and marks read', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final token = 'a' * 64;
    final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    SharedPreferences.setMockInitialValues({
      'connection.server': 'http://127.0.0.1:8080',
      'connection.session': jsonEncode({
        'server': 'http://127.0.0.1:8080',
        'user': 'alice@example.com',
        'token': token,
        'expires': expires,
      }),
    });
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final client = OpenRemoteClient(
      httpClient: MockClient((request) async {
        switch (request.url.path) {
          case '/api/account/notifications':
            return http.Response(
              jsonEncode([
                {
                  'id': '0123456789abcdef',
                  'category': 'update',
                  'title': '服务器维护通知',
                  'body': '今晚 23:00 升级维护，详见 https://example.com/notes',
                  'url': 'https://example.com/notes',
                  'linkLabel': '查看升级说明',
                  'createdAt': 1765000000,
                },
                {
                  'id': 'fedcba9876543210',
                  'category': 'notice',
                  'title': '欢迎使用 OpenRemote',
                  'body': '这是一条普通公告消息。',
                  'createdAt': 1764900000,
                },
              ]),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          case '/api/account/devices':
            return http.Response('[]', 200);
          case '/api/account':
            return http.Response(
              jsonEncode({
                'user': 'alice@example.com',
                'devices': 1,
                'deviceLimit': 8,
              }),
              200,
            );
          default:
            return http.Response('{}', 404);
        }
      }),
    );

    await tester.pumpWidget(OpenRemoteApp(client: client));
    await tester.pumpAndSettle();

    final state = AppScope.of(tester.element(find.byType(AppShell)));
    await tester.runAsync(() => state.refreshNotifications());
    await tester.pumpAndSettle();
    expect(state.notifications, hasLength(2));
    expect(state.unreadNotificationCount, 2);

    // Open full-window Message Center from the bell icon.
    await tester.tap(find.byTooltip('通知'));
    await tester.pumpAndSettle();

    expect(find.text('消息中心'), findsOneWidget);
    expect(find.text('一键已读'), findsOneWidget);
    expect(find.text('服务器维护通知'), findsOneWidget);
    expect(find.text('欢迎使用 OpenRemote'), findsOneWidget);
    // Opening the list alone does NOT mark items read.
    expect(state.unreadNotificationCount, 2);

    // Open first notification detail -> marks only that item read.
    await tester.tap(find.text('服务器维护通知'));
    await tester.pumpAndSettle();
    expect(state.unreadNotificationCount, 1);
    expect(find.text('查看升级说明'), findsWidgets);
    expect(find.text('https://example.com/notes'), findsOneWidget);

    // Navigate back to list and tap "一键已读".
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('消息中心'), findsOneWidget);
    await tester.tap(find.text('一键已读'));
    await tester.pumpAndSettle();
    expect(state.unreadNotificationCount, 0);

    // Exit Message Center back to main screen and verify menu & about dialog.
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('菜单'));
    await tester.pumpAndSettle();
    expect(find.text('锁定'), findsNothing);
    expect(find.text('帮助'), findsNothing);
    expect(find.text('关于'), findsOneWidget);

    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.text('官网'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('服务条款'), findsNothing);
    expect(find.text('隐私政策'), findsNothing);
    expect(find.text('开源许可'), findsNothing);

    // Drain restore()'s 2s deviceDetails/softwareReport timeout timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('standalone notifications window renders list, detail, and read state', (
    tester,
  ) async {
    final rawArgs = jsonEncode({
      'type': 'notifications',
      'mode': 'light',
      'lang': 'zh',
      'accent': 'blue',
      'loggedIn': true,
      'readIds': const <String>[],
      'notifications': [
        {
          'id': 'n1',
          'category': 'notice',
          'title': '独立窗口公告',
          'body': '点击底部卡片即可跳转网页。',
          'url': 'https://example.com/notice',
          'linkLabel': '查看详情',
          'createdAt': 1765000000,
        },
        {
          'id': 'n2',
          'category': 'event',
          'title': '第二条活动消息',
          'body': '活动进行中。',
          'createdAt': 1764900000,
        },
      ],
    });
    expect(isNotificationsWindow(rawArgs), isTrue);
    final decoded = sessionWindowArguments(['multi_window', '2', rawArgs]);
    expect(decoded, isNotNull);
    expect(decoded!['type'], 'notifications');

    tester.view.physicalSize = const Size(720, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(SessionWindowApp(arguments: decoded));
    await tester.pumpAndSettle();

    expect(find.text('消息中心'), findsOneWidget);
    expect(find.text('一键已读'), findsOneWidget);
    expect(find.text('独立窗口公告'), findsOneWidget);
    // In standalone window list view, the back icon is muted (no tooltip button).
    expect(find.byTooltip('返回'), findsNothing);

    await tester.tap(find.text('独立窗口公告'));
    await tester.pumpAndSettle();
    expect(find.text('查看详情'), findsWidgets);
    expect(find.byTooltip('返回'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('消息中心'), findsOneWidget);

    await tester.tap(find.text('一键已读'));
    await tester.pumpAndSettle();
  });
}
