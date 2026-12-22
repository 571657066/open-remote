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

enum MacCloseAction { hide, quit }

enum MacWakeMode { system, pluggedIn, always }

enum MacLoginStatus {
  disabled,
  enabled,
  requiresApproval,
  unsupported,
  unavailable,
}

enum MacAWDLHelper { missing, ready, update, inactive }

class MacAppPreferences {
  const MacAppPreferences({
    required this.closeAction,
    required this.wakeMode,
    required this.loginStatus,
    this.pauseAWDL = true,
    this.awdlExplained = false,
    this.awdlHelper = MacAWDLHelper.missing,
  });

  final MacCloseAction closeAction;
  final MacWakeMode wakeMode;
  final MacLoginStatus loginStatus;

  final bool pauseAWDL;
  final bool awdlExplained;
  final MacAWDLHelper awdlHelper;
}

abstract final class MacApp {
  static const _channel = MethodChannel('openremote/macos_app');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  static Future<MacAppPreferences> preferences() => _preferences('preferences');

  static Future<MacAppPreferences> setCloseAction(MacCloseAction action) =>
      _preferences('setCloseAction', action.name);

  static Future<MacAppPreferences> setWakeMode(MacWakeMode mode) =>
      _preferences('setWakeMode', mode.name);

  static Future<MacAppPreferences> setLaunchAtLogin(bool enabled) =>
      _preferences('setLaunchAtLogin', enabled);

  static Future<MacAppPreferences> openLoginItems() =>
      _preferences('openLoginItems');

  static Future<MacAppPreferences> setPauseAWDL(bool enabled, String prompt) =>
      _preferences('setPauseAWDL', {'enabled': enabled, 'prompt': prompt});

  static Future<MacAppPreferences> removeAWDLHelper(String prompt) =>
      _preferences('removeAWDLHelper', {'prompt': prompt});

  static Future<MacAppPreferences> _preferences(
    String method, [
    Object? arguments,
  ]) async {
    final values = await _channel.invokeMapMethod<String, Object?>(
      method,
      arguments,
    );
    if (values == null) {
      throw const FormatException('Missing macOS preferences');
    }
    return MacAppPreferences(
      closeAction: MacCloseAction.values.byName(
        values['closeAction'] as String,
      ),
      wakeMode: MacWakeMode.values.byName(values['wakeMode'] as String),
      loginStatus: MacLoginStatus.values.byName(
        values['loginStatus'] as String,
      ),
      pauseAWDL: values['pauseAWDL'] != false,
      awdlExplained: values['awdlExplained'] == true,
      awdlHelper:
          MacAWDLHelper.values.asNameMap()[values['awdlHelper']] ??
          MacAWDLHelper.missing,
    );
  }

  static void setAppHandlers({
    Future<void> Function()? onQuit,
    VoidCallback? onOpenSettings,
    VoidCallback? onOpenAbout,
  }) {
    if (!supported) return;
    if (onQuit == null && onOpenSettings == null && onOpenAbout == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'prepareToQuit':
          if (onQuit != null) await onQuit();
        case 'openSettings':
          onOpenSettings?.call();
        case 'openAbout':
          onOpenAbout?.call();
        default:
          throw MissingPluginException();
      }
    });
  }

  static Future<void> setLanguage(String language) =>
      _notify('setLanguage', language);

  static Future<void> setIncomingRequest(bool pending) =>
      _notify('setIncomingRequest', pending);

  static Future<void> showIncomingRequest() => _notify('showIncomingRequest');

  static Future<void> showMainWindow() => _notify('showMainWindow');

  static Future<void> _notify(String method, [Object? argument]) async {
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on MissingPluginException {
      // Widget tests and runners with no macOS application channel.
    }
  }
}
