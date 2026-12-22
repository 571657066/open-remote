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
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_logger.dart';
import 'session_data.dart';

const _native = MethodChannel('openremote_native');

void logSessionStart(String role) {
  if (!AppLogger.enabled) return;
  _versions(role).ignore();
  _permissions(role).ignore();
}

Future<void> _versions(String role) async {
  final app = await PackageInfo.fromPlatform();
  final details = await OpenRemoteNative.deviceDetails();
  AppLogger.log('versions', {
    'side': 'local',
    'role': role,
    ...versionFields(
      Platform.operatingSystem,
      app.version,
      app.buildNumber,
      details?['osVersion'] ?? Platform.operatingSystemVersion,
    ),
  });
}

Future<void> _permissions(String role) async {
  final fields = <String, Object>{
    'role': role,
    'screen': 'na',
    'input': 'na',
    'mic': 'unknown',
  };
  if (ORRemote.supported) {
    final status = await ORRemote.hostPermissions();
    fields['screen'] = status.screenPending
        ? 'pending'
        : status.screen
        ? 'granted'
        : 'denied';
    fields['input'] = status.input ? 'granted' : 'denied';
  }
  if (!Platform.isLinux) {
    try {
      final mic = await _native.invokeMethod<String>('diagnosticMic');
      if (permissions.contains(mic)) fields['mic'] = mic!;
    } on MissingPluginException {
      /* Unsupported older plugin. */
    } on PlatformException {
      /* No authority to query. */
    }
  }
  AppLogger.log('permissions', fields);
}

void denied(String key, String role) {
  if (!{'mic', 'screen', 'input'}.contains(key)) return;
  AppLogger.log('permissions', {
    'role': role,
    key: 'denied',
    'state': 'denied',
  });
}
