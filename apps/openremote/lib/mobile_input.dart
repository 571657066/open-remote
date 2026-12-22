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
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'keyboard.dart';

/// Describes a connected external keyboard or mouse reported by Android or iOS.
@immutable
class MobileInputDevice {
  const MobileInputDevice({
    required this.id,
    required this.name,
    this.detectedLayout,
  });

  final String id;
  final String name;

  /// `'macos'`, `'windows'`, or `null` when the hardware layout is ambiguous.
  final String? detectedLayout;

  @override
  bool operator ==(Object other) =>
      other is MobileInputDevice &&
      other.id == id &&
      other.name == name &&
      other.detectedLayout == detectedLayout;

  @override
  int get hashCode => Object.hash(id, name, detectedLayout);
}

/// Snapshot of connected mobile peripherals and Android accessibility status.
@immutable
class MobilePeripheralsState {
  const MobilePeripheralsState({
    this.keyboards = const [],
    this.mice = const [],
    this.accessibilityEnabled = false,
    this.network,
  });

  final List<MobileInputDevice> keyboards;
  final List<MobileInputDevice> mice;
  final bool accessibilityEnabled;
  final String? network;

  bool get hasKeyboard => keyboards.isNotEmpty;
  bool get hasMouse => mice.isNotEmpty;

  String? get primaryKeyboardName =>
      keyboards.isEmpty ? null : keyboards.first.name;
  String? get primaryMouseName => mice.isEmpty ? null : mice.first.name;

  String? get detectedKeyboardLayout {
    for (final k in keyboards) {
      if (k.detectedLayout == 'macos' || k.detectedLayout == 'windows') {
        return k.detectedLayout;
      }
    }
    return null;
  }

  static MobilePeripheralsState fromNative(
    Map<Object?, Object?> raw, {
    required bool isIOS,
  }) {
    List<MobileInputDevice> parseDevices(
      Object? list,
      String? legacyName, {
      required bool keyboard,
    }) {
      final result = <MobileInputDevice>[];
      if (list is List) {
        for (final item in list) {
          if (item is Map) {
            final name = (item['name'] as String?)?.trim() ?? '';
            if (name.isEmpty) continue;
            final id = item['id']?.toString() ?? name;
            final rawLayout = item['layout'] as String?;
            final layout = keyboard
                ? (rawLayout == 'macos' || rawLayout == 'windows'
                      ? rawLayout
                      : inferKeyboardLayout(name, isIOS: isIOS))
                : null;
            result.add(
              MobileInputDevice(id: id, name: name, detectedLayout: layout),
            );
          }
        }
      }
      if (result.isEmpty && legacyName != null && legacyName.trim().isNotEmpty) {
        final trimmed = legacyName.trim();
        result.add(
          MobileInputDevice(
            id: trimmed,
            name: trimmed,
            detectedLayout: keyboard
                ? inferKeyboardLayout(trimmed, isIOS: isIOS)
                : null,
          ),
        );
      }
      return List.unmodifiable(result);
    }

    final keyboards = parseDevices(
      raw['keyboards'],
      raw['keyboard'] as String?,
      keyboard: true,
    );
    final mice = parseDevices(
      raw['mice'],
      raw['mouse'] as String?,
      keyboard: false,
    );
    return MobilePeripheralsState(
      keyboards: keyboards,
      mice: mice,
      accessibilityEnabled: raw['accessibilityEnabled'] == true,
      network: raw['network'] as String?,
    );
  }
}

/// Best-effort heuristic for external keyboard layout (`'macos'` vs `'windows'`).
/// Returns `null` when uncertain so the user can choose explicitly.
String? inferKeyboardLayout(String? name, {required bool isIOS}) {
  final lower = (name ?? '').trim().toLowerCase();
  if (lower.isEmpty) return isIOS ? null : 'windows';
  const macHints = [
    'magic keyboard',
    'smart keyboard',
    'apple',
    'ipad',
    'macbook',
    'mac ',
    'hhkb',
  ];
  for (final hint in macHints) {
    if (lower.contains(hint)) return 'macos';
  }
  return isIOS ? null : 'windows';
}

/// Per-device persisted external keyboard & mouse preferences on Android/iOS.
/// Stored separately from host-scoped [SessionPreferences] so plugging in a
/// keyboard or mouse behaves consistently across all remote hosts.
class MobileInputSettings extends ChangeNotifier {
  MobileInputSettings();

  static const prefsKey = 'mobile.input.settings';
  static const minSensitivity = 0.2;
  static const maxSensitivity = 3.0;
  static const defaultSensitivity = 1.0;

  /// Lock external mouse pointer inside the remote picture (default ON).
  bool immersiveMouse = true;

  /// Multiplier applied to captured relative pointer deltas.
  double mouseSensitivity = defaultSensitivity;

  /// External keyboard layout for desktop-compatible key mapping (`auto`/`pc`/`mac`).
  ExternalKeyboardLayout keyboardLayout = ExternalKeyboardLayout.auto;

  /// Android supplementary substitution: Right Ctrl -> Cmd (Mac) / Win (Windows).
  /// Enabled by default because Android intercepts hardware Meta keys unless
  /// Full Keyboard Control (AccessibilityService) is active.
  bool androidRightCtrlAsMeta = true;

  /// Android supplementary substitution: Right Alt -> Esc (optional, default OFF).
  bool androidRightAltAsEscape = false;

  /// Android opt-in full keyboard control via dedicated AccessibilityService.
  bool fullKeyboardControl = false;

  Map<String, Object> toJson() => {
    'immersiveMouse': immersiveMouse,
    'mouseSensitivity': mouseSensitivity,
    'keyboardLayout': keyboardLayout.name,
    'androidRightCtrlAsMeta': androidRightCtrlAsMeta,
    'androidRightAltAsEscape': androidRightAltAsEscape,
    'fullKeyboardControl': fullKeyboardControl,
  };

  void applyJson(Object? raw) {
    if (raw is! Map) return;
    if (raw['immersiveMouse'] case final bool v) immersiveMouse = v;
    if (raw['mouseSensitivity'] case final num v when v.isFinite) {
      mouseSensitivity = v.toDouble().clamp(minSensitivity, maxSensitivity);
    }
    keyboardLayout = ExternalKeyboardLayout.parse(raw['keyboardLayout']);
    if (raw['androidRightCtrlAsMeta'] case final bool v) {
      androidRightCtrlAsMeta = v;
    }
    if (raw['androidRightAltAsEscape'] case final bool v) {
      androidRightAltAsEscape = v;
    }
    if (raw['fullKeyboardControl'] case final bool v) {
      fullKeyboardControl = v;
    }
  }

  Future<void> load() async {
    final before = jsonEncode(toJson());
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw != null) applyJson(jsonDecode(raw));
    } catch (_) {
      // Missing storage or corrupt payload: retain defaults.
    }
    if (jsonEncode(toJson()) != before) notifyListeners();
  }

  void update(VoidCallback change) {
    change();
    mouseSensitivity = mouseSensitivity.clamp(minSensitivity, maxSensitivity);
    notifyListeners();
    final encoded = jsonEncode(toJson());
    unawaited(
      SharedPreferences.getInstance().then(
        (prefs) => prefs.setString(prefsKey, encoded),
        onError: (Object _) => false,
      ),
    );
  }
}

/// Deterministic state machine governing native pointer capture (Android
/// `View.requestPointerCapture` / iOS `prefersPointerLocked` + `GCMouse`) and
/// zero-latency local cursor forcing.
class ImmersiveMouseController extends ChangeNotifier {
  ImmersiveMouseController({
    this._settingEnabled = true,
    this._forwardHardware = true,
    this.onCaptureDesiredChanged,
  });

  final ValueChanged<bool>? onCaptureDesiredChanged;

  bool _settingEnabled;
  bool _forwardHardware;
  bool _mouseConnected = false;
  bool _sessionControllable = false;
  bool _appForeground = true;
  bool _overlayOpen = false;
  bool _shortcutPaused = false;
  bool _platformCaptured = false;
  bool _lastDesired = false;

  bool get settingEnabled => _settingEnabled;
  bool get forwardHardware => _forwardHardware;
  bool get mouseConnected => _mouseConnected;
  bool get sessionControllable => _sessionControllable;
  bool get appForeground => _appForeground;
  bool get overlayOpen => _overlayOpen;
  bool get shortcutPaused => _shortcutPaused;
  bool get platformCaptured => _platformCaptured;

  /// Whether native pointer capture should currently be requested.
  bool get shouldCapture =>
      _settingEnabled &&
      _forwardHardware &&
      !_shortcutPaused &&
      _mouseConnected &&
      _sessionControllable &&
      _appForeground &&
      !_overlayOpen;

  /// While immersive mouse is active for this session, force local zero-latency
  /// cursor drawing (host sends cursor shape and hides video-rendered cursor).
  bool get forcesLocalCursor =>
      _settingEnabled &&
      _forwardHardware &&
      !_shortcutPaused &&
      _mouseConnected &&
      _sessionControllable;

  void update({
    bool? settingEnabled,
    bool? forwardHardware,
    bool? mouseConnected,
    bool? sessionControllable,
    bool? appForeground,
    bool? overlayOpen,
    bool? shortcutPaused,
    bool? platformCaptured,
  }) {
    final prevDesired = shouldCapture;
    final prevForces = forcesLocalCursor;
    final prevCaptured = _platformCaptured;
    final prevPaused = _shortcutPaused;

    if (settingEnabled != null) {
      if (settingEnabled != _settingEnabled) {
        // Explicit user change in settings clears any temporary shortcut pause.
        _shortcutPaused = false;
      }
      _settingEnabled = settingEnabled;
    }
    if (forwardHardware != null) _forwardHardware = forwardHardware;
    if (mouseConnected != null) _mouseConnected = mouseConnected;
    if (sessionControllable != null) _sessionControllable = sessionControllable;
    if (appForeground != null) _appForeground = appForeground;
    if (overlayOpen != null) _overlayOpen = overlayOpen;
    if (shortcutPaused != null) _shortcutPaused = shortcutPaused;
    if (platformCaptured != null) _platformCaptured = platformCaptured;

    final nextDesired = shouldCapture;
    if (!nextDesired && platformCaptured == null) {
      // Clear local capture flag proactively while waiting for native release.
      _platformCaptured = false;
    }
    if (nextDesired != _lastDesired) {
      _lastDesired = nextDesired;
      onCaptureDesiredChanged?.call(nextDesired);
    }
    if (nextDesired != prevDesired ||
        forcesLocalCursor != prevForces ||
        _platformCaptured != prevCaptured ||
        _shortcutPaused != prevPaused) {
      notifyListeners();
    }
  }

  /// Toggles pointer capture via keyboard shortcut (Ctrl+Alt+Enter).
  /// Returns `true` if capture is now active, `false` if paused, or `null`
  /// when immersive mouse cannot toggle (disabled in settings or no mouse).
  bool? toggleByShortcut() {
    if (!_settingEnabled ||
        !_forwardHardware ||
        !_mouseConnected ||
        !_sessionControllable) {
      return null;
    }
    update(shortcutPaused: !_shortcutPaused);
    return !_shortcutPaused;
  }

  /// Releases capture cleanly on session exit or disconnect.
  void releaseAll() {
    update(sessionControllable: false, platformCaptured: false);
  }
}

/// Applies captured relative mouse movement ([deltaPx]) to normalized remote
/// cursor coordinates (`0..1`), clamping strictly within the remote picture so
/// the cursor never leaves the remote screen.
Offset applyRelativeMouseDelta({
  required Offset currentCursor,
  required Offset deltaPx,
  required Size screenSize,
  required double sensitivity,
}) {
  if (screenSize.width <= 0 || screenSize.height <= 0) return currentCursor;
  final s = sensitivity.clamp(
    MobileInputSettings.minSensitivity,
    MobileInputSettings.maxSensitivity,
  );
  return Offset(
    (currentCursor.dx + (deltaPx.dx * s) / screenSize.width).clamp(0.0, 1.0),
    (currentCursor.dy + (deltaPx.dy * s) / screenSize.height).clamp(0.0, 1.0),
  );
}

/// Result of processing one hardware key event on mobile.
sealed class MobileKeyAction {
  const MobileKeyAction();
}

class MobileSendKey extends MobileKeyAction {
  const MobileSendKey(this.code, this.down, {this.repeat = false});
  final String code;
  final bool down;
  final bool repeat;
}

class MobileToggleImmersiveMouse extends MobileKeyAction {
  const MobileToggleImmersiveMouse();
}

class MobileDropKey extends MobileKeyAction {
  const MobileDropKey();
}

/// Hardware keyboard pipeline for mobile sessions:
/// 1. Intercepts the local immersive-mouse toggle shortcut (`Ctrl+Alt+Enter`).
/// 2. Applies Android supplementary substitutions (e.g. Right Ctrl -> Cmd/Win,
///    Right Alt -> Esc) when enabled, recording physical->sent bindings so
///    toggling mid-hold never leaves a stuck remote key.
/// 3. Delegates all standard layout mapping to desktop's shared [KeyPipeline]
///    and [KeyboardSettings] (`toMac` / `toWindows`).
class MobileKeyPipeline {
  MobileKeyPipeline({
    required this.keyboardSettings,
    required this.mobileSettings,
    required this.viewerOs,
    String? hostOs,
    String? detectedLayout,
  }) : _desktop = KeyPipeline(
         settings: keyboardSettings,
         viewerOs: viewerOs,
         hostOs: hostOs,
         externalLayout: mobileSettings.keyboardLayout,
         detectedLayout: detectedLayout,
       );

  /// Toggle shortcut for immersive mouse capture (rarely conflicts with macOS/Windows).
  static const immersiveMouseShortcut = KeyCombo(
    KeyMods.ctrl | KeyMods.alt,
    'Enter',
  );

  final KeyboardSettings keyboardSettings;
  final MobileInputSettings mobileSettings;
  final String viewerOs;
  final KeyPipeline _desktop;

  final _physicalDown = <String>{};
  final _substitutedSent = <String, String>{};
  final _shortcutConsumed = <String>{};

  bool get _isAndroid => viewerOs == 'android';

  String? get hostOs => _desktop.hostOs;
  set hostOs(String? value) => _desktop.hostOs = value;

  String? get detectedLayout => _desktop.detectedLayout;
  set detectedLayout(String? value) => _desktop.detectedLayout = value;

  void syncSettings() {
    _desktop.externalLayout = mobileSettings.keyboardLayout;
  }

  /// Resolves the Android supplementary substitution target for [code], or
  /// `null` when normal desktop [KeyPipeline] mapping should run.
  String? _androidSubstitution(String code) {
    if (!_isAndroid) return null;
    if (mobileSettings.androidRightCtrlAsMeta && code == 'ControlRight') {
      return 'MetaRight';
    }
    if (mobileSettings.androidRightAltAsEscape && code == 'AltRight') {
      return 'Escape';
    }
    return null;
  }

  MobileKeyAction handle(
    String code, {
    required bool down,
    bool repeat = false,
  }) {
    syncSettings();
    final isEnter = code == 'Enter' || code == 'NumpadEnter';
    if (down) {
      final alreadyDown = repeat || _physicalDown.contains(code);
      final heldMods = KeyMods.ofAll(_physicalDown) & ~KeyMods.of(code);
      _physicalDown.add(code);

      if (alreadyDown) {
        if (_shortcutConsumed.contains(code)) return const MobileDropKey();
        if (_substitutedSent[code] case final sub?) {
          return MobileSendKey(sub, true, repeat: true);
        }
        return _fromDesktop(_desktop.handle(code, down: true, repeat: true), repeat: true);
      }

      if (isEnter &&
          immersiveMouseShortcut.matches(heldMods, 'Enter')) {
        _shortcutConsumed.add(code);
        return const MobileToggleImmersiveMouse();
      }

      final substituted = _androidSubstitution(code);
      if (substituted != null) {
        _substitutedSent[code] = substituted;
        return MobileSendKey(substituted, true);
      }

      return _fromDesktop(_desktop.handle(code, down: true, repeat: false));
    }

    _physicalDown.remove(code);
    if (_shortcutConsumed.remove(code)) return const MobileDropKey();
    if (_substitutedSent.remove(code) case final sub?) {
      return MobileSendKey(sub, false);
    }
    return _fromDesktop(_desktop.handle(code, down: false));
  }

  MobileKeyAction _fromDesktop(KeyAction action, {bool repeat = false}) =>
      switch (action) {
        SendKey(:final code, :final down) =>
          MobileSendKey(code, down, repeat: repeat),
        RunLocal() || KeepLocal() || DropKey() => const MobileDropKey(),
      };

  void reset() {
    _physicalDown.clear();
    _substitutedSent.clear();
    _shortcutConsumed.clear();
    _desktop.reset();
  }
}
