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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/host_name.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('openremote_native');

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    resetCachedDeviceNameForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('stripHostnameDomainSuffix removes DHCP/mDNS suffixes cleanly', () {
    expect(stripHostnameDomainSuffix('Mac.lan'), 'Mac');
    expect(stripHostnameDomainSuffix('Mac.LAN'), 'Mac');
    expect(stripHostnameDomainSuffix('Studio-Mac.local'), 'Studio-Mac');
    expect(stripHostnameDomainSuffix('Studio-Mac.local.'), 'Studio-Mac');
    expect(stripHostnameDomainSuffix('box.home.arpa'), 'box');
    expect(stripHostnameDomainSuffix('box.localdomain'), 'box');
    expect(stripHostnameDomainSuffix('nas.home.lan'), 'nas');
    expect(stripHostnameDomainSuffix('Workstation 2.0'), 'Workstation 2.0');
    expect(stripHostnameDomainSuffix('示例笔记本'), '示例笔记本');
  });

  test('parseMachineInfoPrettyHostname handles quotes and escapes', () {
    expect(
      parseMachineInfoPrettyHostname(
        '# comment\nICON_NAME=desktop\nPRETTY_HOSTNAME="示例 Linux 工作站"\n',
      ),
      '示例 Linux 工作站',
    );
    expect(
      parseMachineInfoPrettyHostname("PRETTY_HOSTNAME='Office Box'\n"),
      'Office Box',
    );
    expect(
      parseMachineInfoPrettyHostname('PRETTY_HOSTNAME="My \\"Dev\\" PC"\n'),
      'My "Dev" PC',
    );
    expect(
      parseMachineInfoPrettyHostname('PRETTY_HOSTNAME=My\\ Host\n'),
      'My Host',
    );
    expect(
      parseMachineInfoPrettyHostname(
        '# PRETTY_HOSTNAME=Disabled\nCHASSIS=vm\n',
      ),
      isNull,
    );
  });

  test(
    'formatDeviceName preserves explicit computer names and falls back safely',
    () {
      expect(formatDeviceName('示例笔记本', 'macos', stripDomain: false), '示例笔记本');
      expect(
        formatDeviceName('MacBook.v2.lan', 'macos', stripDomain: false),
        'MacBook.v2.lan',
      );
      expect(formatDeviceName('Mac.lan', 'macos', stripDomain: true), 'Mac');
      expect(formatDeviceName('localhost', 'ios', stripDomain: true), 'iPhone');
      expect(
        formatDeviceName('localhost', 'android', stripDomain: true),
        'Android 设备',
      );
      expect(formatDeviceName('', 'web', stripDomain: true), 'Web 浏览器');
      expect(
        formatDeviceName('localhost.localdomain', 'linux', stripDomain: true),
        'Open Remote',
      );
    },
  );

  test('loopback names with a discovery suffix use a generic label', () {
    for (final value in [' localhost.LOCAL. ', '127.0.0.1.lan', '::1']) {
      expect(formatDeviceName(value, 'ios', stripDomain: true), 'iPhone');
      expect(
        formatDeviceName(value, 'linux', stripDomain: true),
        'Open Remote',
      );
    }
  });

  test('truncateDeviceName does not split UTF-16 surrogate pairs', () {
    final emojis = List.filled(60, '💻').join();
    final truncated = truncateDeviceName(emojis, 48);
    expect(truncated.runes.length, 48);
    expect(truncated, List.filled(48, '💻').join());
  });

  test(
    'resolveLocalDeviceName prefers native computerName on macOS and caches it',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'computerName') {
              return '示例笔记本';
            }
            return null;
          });

      final resolved = await resolveLocalDeviceName();
      expect(resolved, '示例笔记本');
      expect(localDeviceName(), '示例笔记本');
    },
  );

  for (final (platform, model) in [
    (TargetPlatform.iOS, 'Demo Phone A'),
    (TargetPlatform.android, 'Demo Phone B'),
  ]) {
    test(
      'uses the mobile device model for $platform instead of the host name',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              return call.method == 'computerName' ? model : null;
            });
        expect(await resolveLocalDeviceName(), model);
        expect(localDeviceName(), model);
      },
    );
  }

  test(
    'resolveLocalDeviceName prefers native computerName on Windows',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'computerName') {
              return 'WORKSTATION-LONG-COMPUTER-NAME';
            }
            return null;
          });

      final resolved = await resolveLocalDeviceName();
      expect(resolved, 'WORKSTATION-LONG-COMPUTER-NAME');
      expect(localDeviceName(), 'WORKSTATION-LONG-COMPUTER-NAME');
    },
  );
}
