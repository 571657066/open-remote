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

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/reconnect.dart';
import 'package:openremote_app/pages/session/remote_stats_tracker.dart';

void main() {
  test('host failures read as words and keep the raw text for details', () {
    for (final (raw, shown) in const [
      ('No interactive desktop is available', '被控端没有可用的桌面，请先在电脑上登录'),
      ('DuplicateOutput 0x80070005', '被控端无法采集屏幕画面'),
      ('无法启动兼容的视频编码器：x', '被控端无法启动视频编码器'),
      ('something odd', '被控端出错，连接已断开'),
      ('显示器被拔掉', '被控端出错：显示器被拔掉'),
    ]) {
      expect(connectionMessage('被控端出错：$raw'), shown);
    }
    expect(connectionMessage('对方已结束远程控制'), '对方已结束远程控制');
  });

  test('a refusing server is named and only retried while reconnecting', () {
    expect(connectionMessage('服务器连接数已满，请稍后再试'), '服务器连接数已满，请稍后再试');
    expect(connectionMessage('无法连接服务器：服务器暂时不可用，请稍后再试（HTTP 502）'), '服务器暂时不可用，请稍后再试');
    final window = ReconnectWindow();
    for (final code in const ['server_full', 'server_unavailable']) {
      expect(window.retry({'errorCode': code, 'error': 'x'}), isFalse);
    }
    window.begin(() {});
    addTearDown(window.end);
    for (final code in const ['server_full', 'server_unavailable']) {
      expect(window.retry({'errorCode': code, 'error': 'x'}), isTrue);
    }
  });

  test('an end with a reason is never retried', () {
    final window = ReconnectWindow()..begin(() {});
    addTearDown(window.end);
    for (final code in const ['host_closed', 'host_failed', 'taken_over', 'admin_ended']) {
      expect(window.retry({'errorCode': code, 'error': 'x'}), isFalse);
    }
  });

  test('ReconnectWindow.transient uses structured errorCode regardless of text', () {
    for (final code in const [
      'session_rejoin',
      'network_unavailable',
      'account_host_unavailable',
      'session_timeout',
      'no_ice_path',
      'signal_disconnected',
    ]) {
      expect(
        ReconnectWindow.transient({'errorCode': code, 'error': 'any text'}),
        isTrue,
        reason: 'expected $code to be transient',
      );
    }
    expect(
      ReconnectWindow.transient({
        'errorCode': 'device_offline',
        'error': '连接已结束或等待超时',
      }),
      isFalse,
    );
  });

  test('ReconnectWindow.retry handles device_offline errorCode when active', () {
    final window = ReconnectWindow();
    expect(window.retry({'errorCode': 'device_offline', 'error': 'offline'}), isFalse);
    window.begin(() {});
    addTearDown(window.end);
    expect(window.retry({'errorCode': 'device_offline', 'error': 'offline'}), isTrue);
    expect(window.retry({'errorCode': 'other_error', 'error': '设备不存在或已离线'}), isFalse);
  });

  test('isRetryableBusyEvent prefers quality_busy errorCode with legacy fallback', () {
    expect(
      isRetryableBusyEvent({'errorCode': 'quality_busy', 'error': 'localized text'}),
      isTrue,
    );
    expect(
      isRetryableBusyEvent({'errorCode': 'other', 'error': '上一项调整尚未完成'}),
      isFalse,
    );
    expect(
      isRetryableBusyEvent({'error': '上一项调整尚未完成'}),
      isTrue,
    );
  });
}
