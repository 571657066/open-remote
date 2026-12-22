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

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_app/pages/phone_session.dart';
import 'package:openremote_app/pages/session.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  for (final phone in [false, true]) {
    testWidgets('${phone ? 'phone' : 'desktop'} reapplies saved lock on exit', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = phone
          ? const Size(430, 880)
          : const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('openremote_native/remote');
      final messenger = tester.binding.defaultBinaryMessenger;
      final settings = <Map<Object?, Object?>>[];
      var viewer = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'viewerStart') {
          return {'id': 'viewer-${++viewer}', 'textureId': 1};
        }
        if (call.method == 'unlockVaultBiometrics') return true;
        if (call.method == 'viewerQuality') {
          final command = call.arguments['command'] as Map;
          if (command['kind'] == 'session-set') {
            settings.add(command['session'] as Map<Object?, Object?>);
          }
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> event(Map<String, Object?> data) async {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('viewerEvent', {'id': 'viewer-$viewer', 'event': data}),
          ),
          (_) {},
        );
        await tester.pump();
      }

      const reported = {
        'supports': ['lock', 'mute', 'volume', 'privacy'],
        'lockOnEnd': false,
        'muted': true,
        'restoreSound': false,
        'privacy': 'black',
        'volume': 42,
        'virtualDisplay': true,
      };
      Future<void> open(
        String host, {
        String mode = 'control',
        String? acceptedMode,
        bool reportCapabilities = true,
        bool expectRestoreBeforeFrame = false,
      }) async {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.clear();
        final target = RemoteTarget(
          server: 'https://example.test',
          token: 'fixture',
          source: 'local-device',
          target: host,
          mode: mode,
          platform: 'windows',
          unlockOwner: 'fixture-account',
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: ORTheme.build(brightness: Brightness.light),
            home: Scaffold(
              body: phone
                  ? PhoneSessionPage(deviceName: host, remote: target)
                  : SessionPreviewPage(deviceName: host, remote: target),
            ),
          ),
        );
        await tester.pump();
        // The status can arrive before the controller has been accepted.
        if (reportCapabilities) {
          await event({'kind': 'session-state', 'session': reported});
        }
        expect(settings, isEmpty);
        final granted = acceptedMode ?? mode;
        await event({'kind': 'accepted', 'mode': granted});
        if (expectRestoreBeforeFrame) {
          expect(settings.single['lockOnEnd'], true);
        }
        await event({'kind': 'video-size', 'width': 1920, 'height': 1080});
        if (granted == 'control') await event({'kind': 'unlock-ready'});
        await tester.pumpAndSettle();
      }

      Future<void> showPhoneControls() async {
        await tester.tap(
          find.descendant(
            of: find.byType(ORSessionDock),
            matching: find.text('Controls'),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> showPhoneSecurity() async {
        final security = find.text('Security').hitTestable();
        await tester.ensureVisible(security);
        await tester.tap(security);
        await tester.pumpAndSettle();
      }

      await open('first', reportCapabilities: !phone);
      expect(settings, isEmpty);
      if (phone) {
        await showPhoneControls();
        await showPhoneSecurity();
        final waiting = find.text(
          'Waiting for security capabilities from the remote device…',
        );
        expect(waiting, findsOneWidget);
        await tester.tap(find.text('Lock remote on exit'));
        expect(settings, isEmpty);
        await event({'kind': 'session-state', 'session': reported});
        expect(waiting, findsNothing);
      } else {
        final security = find.descendant(
          of: find.byType(ORCascadingMenu),
          matching: find.text('Security'),
        );
        await tester.tap(security);
        await tester.pumpAndSettle();
      }
      expect(find.text('Set up and test auto-unlock first.'), findsOneWidget);
      await tester.tap(find.text('Two-step verification'));
      await tester.pumpAndSettle();
      expect(
        find.text('Verify on this device before unlocking'),
        findsOneWidget,
      );
      Navigator.of(tester.element(find.byType(ORDialog))).pop();
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(
          phone ? 'Lock remote on exit' : 'Lock remote when session ends',
        ),
      );
      await tester.pumpAndSettle();
      expect(settings.single['lockOnEnd'], true);

      await open('second');
      expect(settings, isEmpty);
      await open('first', mode: 'control', acceptedMode: 'view');
      expect(settings, isEmpty);
      if (phone) {
        await showPhoneControls();
        await tester.tap(find.text('View only').hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('View only: input is not sent'), findsOneWidget);
        await showPhoneSecurity();
        final viewPermission = find.descendant(
          of: find.byKey(const ValueKey('session-panel-security')),
          matching: find.text(
            'The remote device only allows view-only access',
          ),
        );
        expect(viewPermission, findsOneWidget);
        await tester.tap(find.text('Lock remote on exit'));
        expect(settings, isEmpty);
      }
      await open('first', expectRestoreBeforeFrame: true);
      expect(settings.single, {
        'lockOnEnd': true,
        'muted': true,
        'restoreSound': false,
        'privacy': 'black',
        'volume': -1,
        'virtualDisplay': true,
      });
      await event({'kind': 'session-state', 'session': reported});
      expect(settings, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      '${phone ? 'phone' : 'desktop'} mutes remote by default across event orders and remembers opt-out',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        debugDefaultTargetPlatformOverride = phone
            ? TargetPlatform.android
            : TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = phone
            ? const Size(430, 880)
            : const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        const channel = MethodChannel('openremote_native/remote');
        final messenger = tester.binding.defaultBinaryMessenger;
        final settings = <Map<Object?, Object?>>[];
        var viewer = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'viewerStart') {
            return {'id': 'viewer-${++viewer}', 'textureId': 1};
          }
          if (call.method == 'unlockVaultBiometrics') return true;
          if (call.method == 'viewerQuality') {
            final command = call.arguments['command'] as Map;
            if (command['kind'] == 'session-set') {
              settings.add(command['session'] as Map<Object?, Object?>);
            }
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        Future<void> event(Map<String, Object?> data) async {
          await messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('viewerEvent', {'id': 'viewer-$viewer', 'event': data}),
            ),
            (_) {},
          );
          await tester.pump();
        }

        Future<void> mount(String host, {String mode = 'control'}) async {
          await tester.pumpWidget(const SizedBox.shrink());
          settings.clear();
          final target = RemoteTarget(
            server: 'https://example.test',
            token: 'fixture',
            source: 'local-device',
            target: host,
            mode: mode,
            platform: 'windows',
            unlockOwner: 'fixture-account',
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: ORTheme.build(brightness: Brightness.light),
              home: Scaffold(
                body: phone
                    ? PhoneSessionPage(deviceName: host, remote: target)
                    : SessionPreviewPage(deviceName: host, remote: target),
              ),
            ),
          );
          await tester.pump();
        }

        const unmutedHost = {
          'supports': ['lock', 'mute', 'volume', 'privacy'],
          'lockOnEnd': false,
          'muted': false,
          'restoreSound': true,
          'privacy': 'off',
          'volume': 45,
          'virtualDisplay': false,
        };

        // 1. accepted arrives before session-state -> sends muted=true.
        await mount('host-a');
        await event({'kind': 'accepted', 'mode': 'control'});
        expect(settings, isEmpty);
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, hasLength(1));
        expect(settings.single, containsPair('muted', true));
        expect(settings.single, containsPair('restoreSound', true));
        // Host confirms muted=true; no duplicate set-session.
        await event({
          'kind': 'session-state',
          'session': {...unmutedHost, 'muted': true},
        });
        expect(settings, hasLength(1));

        // 2. session-state arrives before accepted -> waits for accepted(control),
        // then sends muted=true once.
        await mount('host-a');
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, isEmpty);
        await event({'kind': 'accepted', 'mode': 'control'});
        expect(settings, hasLength(1));
        expect(settings.single, containsPair('muted', true));

        // 3. Initial empty supports does not consume _restored before real supports arrive.
        await mount('host-a');
        await event({'kind': 'accepted', 'mode': 'control'});
        await event({
          'kind': 'session-state',
          'session': {...unmutedHost, 'supports': <String>[]},
        });
        expect(settings, isEmpty);
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, hasLength(1));
        expect(settings.single, containsPair('muted', true));

        // 4. Host without mute capability -> does not send muted=true.
        await mount('host-no-mute');
        await event({'kind': 'accepted', 'mode': 'control'});
        await event({
          'kind': 'session-state',
          'session': {
            ...unmutedHost,
            'supports': ['lock', 'privacy'],
          },
        });
        expect(settings, isEmpty);

        // 5. View-only session -> does not mute host.
        await mount('host-a', mode: 'view');
        await event({'kind': 'accepted', 'mode': 'view'});
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, isEmpty);

        // 6. Explicit opt-out persists security.muted=false for this host only.
        await mount('host-a');
        await event({'kind': 'accepted', 'mode': 'control'});
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, hasLength(1));
        expect(settings.single['muted'], true);
        await event({'kind': 'video-size', 'width': 1920, 'height': 1080});
        await tester.pumpAndSettle();

        if (phone) {
          await tester.tap(
            find.descendant(
              of: find.byType(ORSessionDock),
              matching: find.text('Controls'),
            ),
          );
          await tester.pumpAndSettle();
          final security = find.text('Security').hitTestable();
          await tester.ensureVisible(security);
          await tester.tap(security);
          await tester.pumpAndSettle();
        } else {
          final security = find.descendant(
            of: find.byType(ORCascadingMenu),
            matching: find.text('Security'),
          );
          await tester.tap(security);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Keep remote muted'));
        await tester.pumpAndSettle();
        expect(settings, hasLength(2));
        expect(settings.last['muted'], false);

        // Reconnecting to host-a keeps user's explicit opt-out (muted=false).
        await mount('host-a');
        await event({'kind': 'accepted', 'mode': 'control'});
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, isEmpty);

        // A different host with no saved opt-out still defaults to muted=true.
        await mount('host-b');
        await event({'kind': 'accepted', 'mode': 'control'});
        await event({'kind': 'session-state', 'session': unmutedHost});
        expect(settings, hasLength(1));
        expect(settings.single['muted'], true);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
