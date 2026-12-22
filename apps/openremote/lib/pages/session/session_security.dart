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

import 'session_preferences.dart';

typedef SessionSecurityOptions = ({
  String privacy,
  bool lockOnEnd,
  bool muted,
  bool restoreSound,
});

/// Remembers explicit choices while leaving other settings at the host defaults
/// (except host speaker mute, which defaults to on when supported).
class SessionSecurityPreferences {
  SessionSecurityPreferences(this._preferences);

  final SessionPreferences _preferences;
  bool _restored = false;

  void reset() => _restored = false;

  void remember(SessionSecurityOptions before, SessionSecurityOptions after) {
    if (before.privacy != after.privacy) {
      _preferences.write('security.privacy', after.privacy);
    }
    if (before.lockOnEnd != after.lockOnEnd) {
      _preferences.write('security.lockOnEnd', after.lockOnEnd);
    }
    if (before.muted != after.muted) {
      _preferences.write('security.muted', after.muted);
    }
    if (before.restoreSound != after.restoreSound) {
      _preferences.write('security.restoreSound', after.restoreSound);
    }
  }

  SessionSecurityOptions? restore(
    SessionSecurityOptions current,
    Set<String>? supports,
  ) {
    if (_restored || supports == null || supports.isEmpty) return null;
    _restored = true;
    final privacy = _preferences.read<String>('security.privacy');
    final restored = (
      privacy:
          supports.contains('privacy') &&
              (privacy == 'off' ||
                  privacy == 'black' ||
                  (privacy == 'blur' && supports.contains('blur')))
          ? privacy!
          : current.privacy,
      lockOnEnd: supports.contains('lock')
          ? _preferences.read<bool>('security.lockOnEnd') ?? current.lockOnEnd
          : current.lockOnEnd,
      muted: supports.contains('mute')
          ? _preferences.read<bool>('security.muted') ?? true
          : current.muted,
      restoreSound: supports.contains('mute') || supports.contains('volume')
          ? _preferences.read<bool>('security.restoreSound') ??
                current.restoreSound
          : current.restoreSound,
    );
    return restored == current ? null : restored;
  }
}

/// The host's privacy screen, lock-on-end and sound for this session;
/// drives the title-bar shield colour. In a live session the host reports
/// what it supports and what is in effect ([apply]); changes made here go
/// to it through [send] and show at once, then settle on its answer.
class SessionSecurity extends ChangeNotifier {
  SessionSecurity({this.preferences});

  final SessionSecurityPreferences? preferences;
  bool _rememberChanges = false;
  String privacy = 'off';
  bool muted = true;
  bool autoLock = false;
  bool restoreSound = true;

  /// The host captures a virtual screen it added (its monitor is off or
  /// missing).
  bool virtualDisplay = false;

  /// The host's output volume, 0–100; null: unknown.
  int? volume;

  /// What the host supports ("privacy", "blur", "lock", "mute", "volume");
  /// null: not a live session (preview mode), everything shown.
  Set<String>? supports;

  /// Sends the settings to the host (a live session).
  void Function(SessionSecurity state, {int? volume})? send;

  bool can(String feature) => supports == null || supports!.contains(feature);

  bool get needsAttention => privacy == 'off';

  SessionSecurityOptions get _options => (
    privacy: privacy,
    lockOnEnd: autoLock,
    muted: muted,
    restoreSound: restoreSound,
  );

  void startConnection() {
    supports = <String>{};
    _rememberChanges = false;
    preferences?.reset();
  }

  void restorePreferences() {
    _rememberChanges = true;
    final restored = preferences?.restore(_options, supports);
    if (restored == null) return;
    privacy = restored.privacy;
    autoLock = restored.lockOnEnd;
    muted = restored.muted;
    restoreSound = restored.restoreSound;
    notifyListeners();
    send?.call(this);
  }

  /// A change from this side's UI.
  void update(VoidCallback f, {int? setVolume}) {
    final before = _options;
    f();
    if (_rememberChanges && send != null && supports?.isNotEmpty == true) {
      preferences?.remember(before, _options);
    }
    if (setVolume != null) volume = setVolume;
    notifyListeners();
    send?.call(this, volume: setVolume);
  }

  /// The host's session-state.
  void apply(Map<Object?, Object?> state) {
    final p = state['privacy'];
    if (p is String) privacy = p;
    autoLock = state['lockOnEnd'] == true;
    muted = state['muted'] == true;
    restoreSound = state['restoreSound'] != false;
    virtualDisplay = state['virtualDisplay'] == true;
    final v = state['volume'];
    volume = v is num && v >= 0 ? v.toInt() : null;
    final list = state['supports'];
    supports = list is List
        ? {
            for (final f in list)
              if (f is String) f,
          }
        : <String>{};
    notifyListeners();
  }
}
