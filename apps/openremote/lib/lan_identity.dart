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

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The reference is public. Key material only lives in the native vault and
/// in the running LAN helper. Never replace an unreadable paired identity.
class LanIdentity {
  LanIdentity(this._prefs, this.deviceId, {required this.macOS});

  static const _channel = MethodChannel('openremote_native/remote');
  static const _reference = 'lan.identity.mac.v1';
  final SharedPreferences _prefs;
  final String deviceId;
  final bool macOS;
  String? _provisional;
  static final _valid = RegExp(r'^[0-9a-f]{64}$');

  static String _hex(int bytes) {
    final rng = Random.secure();
    return List.generate(
      bytes,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static String _slot(String id) => [
    id.substring(0, 8),
    id.substring(8, 12),
    id.substring(12, 16),
    id.substring(16, 20),
    id.substring(20),
  ].join('-');

  static Map<String, Object> _args(String slot, {required bool managed}) => {
    'slot': slot,
    'verify': false,
    if (managed) 'purpose': 'lan',
  };

  Future<String> load({required bool hasPairs}) async {
    final stored = macOS ? _prefs.getString(_reference) : null;
    // A self-signed macOS upgrade can require a Keychain prompt. An
    // installation with no local trust should be able to browse immediately.
    if (macOS && !hasPairs) {
      return _provisional ??= _hex(32);
    }
    final args = _args(stored ?? _slot(deviceId), managed: stored != null);
    final old = await _channel.invokeMethod<Object?>('unlockVaultRead', args);
    if (old is String && _valid.hasMatch(old)) return old;
    if (hasPairs || stored != null || old != null && old != false) {
      throw const LanIdentityUnavailable();
    }
    final seed = _hex(32);
    await _write(args, seed);
    return seed;
  }

  static Future<void> _write(Map<String, Object> args, String seed) async {
    if (await _channel.invokeMethod<bool>('unlockVaultWrite', {
          ...args,
          'secret': seed,
        }) !=
        true) {
      throw const LanIdentityUnavailable();
    }
  }

  /// The key that authenticated discovery and the confirmation code must
  /// be durable before we tell the peer that the user approved.
  Future<void> confirm() async {
    final seed = _provisional;
    if (seed == null) return;
    final previous = _prefs.getString(_reference);
    final slot = _slot(_hex(16));
    final args = _args(slot, managed: true);
    await _write(args, seed);
    if (!await _prefs.setString(_reference, slot)) {
      await _channel.invokeMethod<bool>('unlockVaultDelete', args);
      throw const LanIdentityUnavailable();
    }
    _provisional = null;
    // A previous installation with no remaining pairings can leave an
    // unused local key. Never delete legacy unlock credentials.
    if (previous != null && previous != slot) {
      _channel
          .invokeMethod<bool>(
            'unlockVaultDelete',
            _args(previous, managed: true),
          )
          .ignore();
    }
  }
}

class LanIdentityUnavailable implements Exception {
  const LanIdentityUnavailable();
}
