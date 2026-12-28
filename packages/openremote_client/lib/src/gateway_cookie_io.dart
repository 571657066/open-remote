// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

import 'dart:convert';
import 'dart:io';

import 'gateway_cookie_pure.dart';

String? _cachedPath;
DateTime? _cachedMod;
DateTime _lastRead = DateTime.fromMillisecondsSinceEpoch(0);
Map<String, Object?>? _cachedMap;

/// Resolves the shared fnos-gateway.json path written by `open-remote fnos-auth`.
String fnosGatewayFilePath() {
  final env = Platform.environment['OPENREMOTE_GATEWAY_FILE'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  final envMap = Platform.environment;
  final String? base;
  if (Platform.isMacOS) {
    base = envMap['HOME'] == null ? null : '${envMap['HOME']}/Library/Application Support';
  } else if (Platform.isWindows) {
    base = envMap['APPDATA'];
  } else {
    final home = envMap['HOME'];
    base = envMap['XDG_CONFIG_HOME'] ?? (home == null ? null : '$home/.config');
  }
  if (base == null || base.isEmpty) return '';
  return '$base${Platform.pathSeparator}OpenRemote${Platform.pathSeparator}fnos-gateway.json';
}

Map<String, Object?>? _readEntry() {
  final path = fnosGatewayFilePath();
  if (path.isEmpty) return null;
  try {
    final file = File(path);
    final mod = file.statSync().modified;
    final now = DateTime.now();
    if (_cachedPath == path &&
        _cachedMod == mod &&
        now.difference(_lastRead).inSeconds.abs() < 10) {
      return _cachedMap;
    }
    final raw = jsonDecode(file.readAsStringSync());
    _cachedPath = path;
    _cachedMod = mod;
    _lastRead = now;
    _cachedMap = raw is Map ? raw.cast<String, Object?>() : null;
    return _cachedMap;
  } catch (_) {
    _cachedMap = null;
    return null;
  }
}

/// Returns the fnOS gateway Cookie header value for [uri], or '' when none applies.
String gatewayCookieFor(Uri uri) => matchGatewayCookie(_readEntry(), uri);
