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
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../process_session_window.dart';
import 'remote_models.dart';

class SessionPreferenceHost {
  const SessionPreferenceHost.device(this.server, this.id) : _kind = 'device';
  const SessionPreferenceHost.assist(this.server, this.id) : _kind = 'assist';

  static SessionPreferenceHost? fromTarget(RemoteTarget? target) {
    if (target == null) return null;
    if (target.isAssist) {
      return SessionPreferenceHost.assist(target.server, target.assistTarget!);
    }
    if (target.target.isEmpty) return null;
    return SessionPreferenceHost.device(
      target.isLan ? 'openremote://lan' : target.server,
      target.target,
    );
  }

  final String server, id, _kind;
}

/// Settings belong to the controller installation and the host's stable ID.
class SessionPreferences {
  SessionPreferences(String surface, SessionPreferenceHost? host)
    : _prefix = host == null
          ? null
          : 'session.host.$surface.${jsonEncode([host.server, host._kind, host.id])}';

  final String? _prefix;
  final _changed = <String, Object>{};
  SharedPreferences? _store;

  String get windowKey => _prefix ?? 'temporary';
  bool get hasHost => _prefix != null;

  Future<void> load() async {
    try {
      final store = await SharedPreferences.getInstance();
      // Other Flutter engines can write preferences between remote windows.
      await store.reload();
      _store = store;
    } catch (_) {
      // A storage failure must not block the session.
    }
  }

  T? read<T>(String name, {String? legacyKey}) {
    final key = _key(name);
    final value =
        _changed[name] ??
        (key == null ? null : _store?.get(key)) ??
        (legacyKey == null ? null : _store?.get(legacyKey));
    return value is T ? value : null;
  }

  void write(String name, Object value, {String? legacyKey}) {
    final key = _key(name) ?? legacyKey;
    if (key == null) return;
    _changed[name] = value;
    unawaited(_write(key, value));
  }

  String? _key(String name) => _prefix == null ? null : '$_prefix.$name';

  Future<void> _write(String key, Object value) async {
    try {
      final child = ProcessSessionWindows.child;
      if (child != null) {
        await child.preference('preference.write', key, value);
        return;
      }
      final store = _store ?? await SharedPreferences.getInstance();
      await switch (value) {
        bool value => store.setBool(key, value),
        int value => store.setInt(key, value),
        String value => store.setString(key, value),
        _ => throw ArgumentError.value(value, 'value'),
      };
    } catch (_) {
      // Keep the in-session setting usable even if persistence fails.
    }
  }
}
