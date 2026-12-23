// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/file_transfer/file_transfer_window.dart';
import 'package:openremote_app/keyboard.dart';
import 'package:openremote_app/main.dart';
import 'package:openremote_app/mock.dart';
import 'package:openremote_app/pages/device_detail.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_diagnostics.dart';
import 'package:openremote_app/pages/session/stream_stall_monitor.dart';
import 'package:openremote_app/state.dart';
import 'package:openremote_app/strings.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LinuxTestClient extends OpenRemoteClient {
  _LinuxTestClient(this.deviceList)
      : super(
          httpClient: MockClient((request) async {
            if (request.url.path == '/api/accounts/login') {
              return http.Response(
                jsonEncode({
                  'user': 'linux@example.com',
                  'token': 'a' * 64,
                  'expires':
                      DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                }),
                200,
              );
            }
            return http.Response('{}', 404);
          }),
        );

  final List<RemoteDevice> deviceList;

  @override
  Future<List<RemoteDevice>> devices() async => deviceList;

  @override
  Future<AccountInfo> account() async => const AccountInfo(
    user: 'linux@example.com',
    devices: 2,
    deviceLimit: 8,
  );
}

RemoteDevice _linuxRemoteDevice({
  String id = '11111111111111111111111111111111',
  String name = 'Ubuntu X11 Host',
}) => RemoteDevice(
  id: id,
  name: name,
  platform: 'linux',
  online: true,
  busy: false,
  accepts: true,
  filesOnline: true,
  tools: true,
  details: const DeviceDetails(osVersion: 'Ubuntu 24.04.1 LTS'),
);

void main() {
  test('Linux is supported as a local Flutter host and remote target', () {
    expect(ORRemote.supportsHostPlatform('macos'), isTrue);
    expect(ORRemote.supportsHostPlatform('windows'), isTrue);
    expect(ORRemote.supportsHostPlatform('linux'), isTrue);

    expect(ORRemote.supportsRemoteHostPlatform('macos'), isTrue);
    expect(ORRemote.supportsRemoteHostPlatform('windows'), isTrue);
    expect(ORRemote.supportsRemoteHostPlatform('linux'), isTrue);
    expect(ORRemote.supportsRemoteHostPlatform('ios'), isFalse);
  });

  test('Linux desktop exposes local hosting, viewing, files and shortcuts', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(ORRemote.supported, isTrue);
    expect(ORRemote.viewerSupported, isTrue);
    expect(desktopFilesSupported, isTrue);
    expect(ORKeyboardHook.supported, isTrue);
  });

  test('MockDevice.fromRemote maps Linux device as controllable with icon', () {
    final dev = MockDevice.fromRemote(_linuxRemoteDevice());
    expect(dev.platform, ORDevicePlatform.linux);
    expect(dev.os, 'Linux');
    expect(dev.supportsRemoteControl, isTrue);
    expect(dev.controllable, isTrue);
  });

  test('Linux RemoteTarget supports files, diagnostics, stall report and Ctrl command key', () {
    const target = RemoteTarget(
      server: 'http://127.0.0.1:8080',
      token: 'tok',
      source: '22222222222222222222222222222222',
      target: '11111111111111111111111111111111',
      mode: 'control',
      platform: 'linux',
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      expect(supportsFileTarget(target), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    final diag = SessionDiagnostics();
    final diagJson = jsonDecode(
      diag.report(viewerPlatform: 'macos', hostPlatform: 'linux'),
    ) as Map<String, Object?>;
    expect(diagJson['hostPlatform'], 'linux');

    final stall = StreamStallMonitor(foreground: () => true);
    expect(stall, isNotNull);

    final keys = KeyPipeline(
      settings: KeyboardSettings(),
      viewerOs: 'macos',
      hostOs: 'linux',
    );
    keys.handle('ControlLeft', down: true);
    expect(keys.remoteCommandHeld, isTrue);
    keys.handle('ControlLeft', down: false);
    expect(keys.remoteCommandHeld, isFalse);
  });

  testWidgets('Chinese and English Linux platform labels and mic copy', (tester) async {
    late S zhStrings;
    late S enStrings;

    await tester.pumpWidget(
      Localizations(
        locale: const Locale('zh'),
        delegates: const [DefaultWidgetsLocalizations.delegate],
        child: Builder(
          builder: (context) {
            zhStrings = S.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpWidget(
      Localizations(
        locale: const Locale('en'),
        delegates: const [DefaultWidgetsLocalizations.delegate],
        child: Builder(
          builder: (context) {
            enStrings = S.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(zhStrings.platformName(ORDevicePlatform.linux), 'Linux');
    expect(zhStrings.platformLabel('linux'), 'Linux');
    expect(zhStrings.micInstallOnHost(windows: false, linux: true),
        contains('Linux'));
    expect(zhStrings.microphoneError('linux-microphone-unsupported'),
        contains('Linux'));

    expect(enStrings.platformName(ORDevicePlatform.linux), 'Linux');
    expect(enStrings.platformLabel('linux'), 'Linux');
    expect(enStrings.micInstallOnHost(windows: false, linux: true),
        contains('Linux'));
    expect(enStrings.microphoneError('linux-microphone-unsupported'),
        contains('Linux'));
  });

  testWidgets('Phone device list displays Linux host with Tux icon and opens DeviceDetailPage', (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppState.demoMode = false;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final client = _LinuxTestClient([_linuxRemoteDevice()]);
    await tester.pumpWidget(OpenRemoteApp(client: client));
    await tester.pumpAndSettle();

    final state = AppScope.of(tester.element(find.byType(ORTabBar)));
    await tester.runAsync(() async {
      await state.setServer('http://127.0.0.1:8080', save: false);
      await state.signIn('linux@example.com', 'password123', register: false);
    });
    await tester.pumpAndSettle();

    expect(find.text('Ubuntu X11 Host'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ORPlatformIcon &&
            widget.platform == ORDevicePlatform.linux,
      ),
      findsWidgets,
    );

    await tester.tap(find.text('Ubuntu X11 Host'));
    await tester.pumpAndSettle();

    expect(find.byType(DeviceDetailPage), findsOneWidget);
    // Verify Terminal tool is offered for Linux devices.
    expect(find.text('终端'), findsAtLeastNWidgets(1));
    // Let the two-second limit on reading the local device name run out.
    await tester.pump(const Duration(seconds: 2));
  });
}
