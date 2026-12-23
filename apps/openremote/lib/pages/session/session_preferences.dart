// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
