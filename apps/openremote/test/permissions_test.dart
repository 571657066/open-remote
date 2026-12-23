// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/permissions.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _remoteChannel = MethodChannel('openremote_native/remote');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'MacPermissionGuide prompts once on missing Full Disk Access and banner opens fullDisk pane',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});

      var fullDisk = false;
      final openedPanes = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_remoteChannel, (call) async {
        switch (call.method) {
          case 'hostPermissions':
            return {
              'screen': true,
              'input': true,
              'fullDisk': fullDisk,
              'screenPending': false,
            };
          case 'openPermissionSettings':
            openedPanes.add(
              ((call.arguments as Map)['pane'] as String?) ?? '',
            );
            return null;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_remoteChannel, null));

      late BuildContext rootContext;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: const [Locale('zh'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: ORTheme.build(brightness: Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                rootContext = ctx;
                return const Column(
                  children: [
                    HostPermissionBanner(),
                    Expanded(child: HostPermissionRows()),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Banner and Settings › 安全 both surface Full Disk Access when missing.
      expect(find.textContaining('未开启被控权限'), findsOneWidget);
      expect(find.text('完全磁盘访问权限'), findsOneWidget);

      // First login triggers unified checklist modal once.
      final firstRun = MacPermissionGuide.onLogin(rootContext);
      await tester.pumpAndSettle();
      expect(find.text('开启被控权限'), findsOneWidget);

      // Tapping "去授权" for Full Disk Access opens Privacy_AllFiles pane.
      await tester.tap(find.text('去授权').last);
      await tester.pump();
      expect(openedPanes, ['fullDisk']);

      // Dismissing with "稍后再说" persists the flag so second login stays quiet.
      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();
      await firstRun;

      await MacPermissionGuide.onLogin(rootContext);
      await tester.pumpAndSettle();
      expect(find.text('开启被控权限'), findsNothing);

      // Banner remains available, opens checklist, and disappears once granted.
      await tester.tap(find.text('去开启'));
      await tester.pumpAndSettle();
      expect(find.text('开启被控权限'), findsOneWidget);

      fullDisk = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未开启被控权限'), findsNothing);
    },
  );
}
