// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
