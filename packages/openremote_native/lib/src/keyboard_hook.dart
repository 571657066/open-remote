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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Takes this side's keys before the system acts on them, while a session
/// window controls a remote with 发送系统快捷键到被控端 on: macOS (an event
/// tap, needs Accessibility) and Windows (a low-level keyboard hook).
///
/// Taken keys arrive as [events] instead of Flutter key events:
/// `{kind: key, code: 'KeyV', down: true, repeat: false}`. Exceptions (and,
/// on macOS, Shift/Control/Option/Command themselves) still reach Flutter
/// and the system. `{kind: active, active: false}` means the window lost
/// the front and the hook was let go; `true` when it is back and taken
/// again.
abstract final class ORKeyboardHook {
  static const _channel = MethodChannel('openremote_native/keyboard');
  static final _events = StreamController<Map<String, Object?>>.broadcast();
  static bool _listening = false;

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux);

  static Stream<Map<String, Object?>> get events {
    _listen();
    return _events.stream;
  }

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method == 'event' && args is Map) _events.add(args.cast<String, Object?>());
    });
  }

  /// Starts taking keys for this engine's window. [exceptions]: combinations
  /// left to the system, as `{mods: ctrl 1 | alt 2 | shift 4 | meta 8, key:
  /// 'Tab'}`. Returns 'ok', 'permission' (macOS: Accessibility is off) or
  /// 'unsupported'.
  static Future<String> start({List<Map<String, Object>> exceptions = const []}) async {
    if (!supported) return 'unsupported';
    _listen();
    try {
      return await _channel.invokeMethod<String>('start', {'exceptions': exceptions}) ?? 'unsupported';
    } on MissingPluginException {
      return 'unsupported';
    } on PlatformException {
      return 'unsupported';
    }
  }

  /// Lets go of the keys.
  static Future<void> stop() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing was taken.
    }
  }
}
