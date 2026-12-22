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

import 'host_name_stub.dart' if (dart.library.io) 'host_name_io.dart' as impl;

const int maxDeviceNameRunes = 48;

final RegExp _lanDomainSuffix = RegExp(
  r'\.(?:local|lan|localdomain|home\.arpa|home|internal|localnet)$',
  caseSensitive: false,
);

String? _cachedDeviceName;

/// Strips trailing dots and common mDNS / DHCP LAN suffixes (e.g. `.local`,
/// `.lan`, `.home.arpa`) from a raw hostname fallback. Never call this on an
/// explicit user-facing computer name such as macOS ComputerName or Linux
/// PRETTY_HOSTNAME, which may legitimately contain dots.
String stripHostnameDomainSuffix(String raw) {
  var value = raw.trim();
  while (value.endsWith('.')) {
    value = value.substring(0, value.length - 1).trim();
  }
  while (true) {
    final next = value.replaceFirst(_lanDomainSuffix, '').trim();
    if (next == value) break;
    value = next;
  }
  return value;
}

/// Parses `PRETTY_HOSTNAME=...` from `/etc/machine-info` (`machine-info(5)`).
String? parseMachineInfoPrettyHostname(String content) {
  for (final rawLine in content.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (!line.startsWith('PRETTY_HOSTNAME=')) continue;
    var value = line.substring('PRETTY_HOSTNAME='.length).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = _unescapeDoubleQuoted(value.substring(1, value.length - 1));
    } else if (value.length >= 2 && value.startsWith("'") && value.endsWith("'")) {
      value = value.substring(1, value.length - 1);
    } else {
      value = _unescapeUnquoted(value);
    }
    final cleaned = value.trim();
    if (cleaned.isNotEmpty) return cleaned;
  }
  return null;
}

String _unescapeDoubleQuoted(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == r'\' && i + 1 < s.length) {
      i++;
    }
    out.write(s[i]);
  }
  return out.toString();
}

String _unescapeUnquoted(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == r'\' && i + 1 < s.length) {
      i++;
    }
    out.write(s[i]);
  }
  return out.toString();
}

/// Truncates [value] to at most [maxRunes] Unicode scalar values without
/// splitting UTF-16 surrogate pairs.
String truncateDeviceName(String value, [int maxRunes = maxDeviceNameRunes]) {
  final runes = value.runes;
  if (runes.length <= maxRunes) return value;
  return String.fromCharCodes(runes.take(maxRunes));
}

/// Formats a raw OS computer name or fallback hostname into the user-visible
/// device name for [platform].
String formatDeviceName(
  String raw,
  String platform, {
  bool stripDomain = false,
}) {
  final candidate = (stripDomain ? stripHostnameDomainSuffix(raw) : raw).trim();
  final lower = candidate.toLowerCase();
  if (candidate.isEmpty ||
      lower == 'localhost' ||
      lower == '127.0.0.1' ||
      lower == '::1') {
    return switch (platform) {
      'web' => 'Web 浏览器',
      'android' => 'Android 设备',
      'ios' => 'iPhone',
      _ => 'Open Remote',
    };
  }
  return truncateDeviceName(candidate);
}

/// Resolves the stable, user-visible computer name asynchronously (using native
/// APIs on macOS/Windows and `/etc/machine-info` / `/etc/hostname` on Linux)
/// and caches it for subsequent synchronous [localDeviceName] calls.
Future<String> resolveLocalDeviceName() async {
  final platform = localPlatform();
  final resolved = await impl.resolveHostName(platform);
  final formatted = resolved != null
      ? formatDeviceName(
          resolved.name,
          platform,
          stripDomain: resolved.stripDomain,
        )
      : formatDeviceName(impl.hostName(), platform, stripDomain: true);
  _cachedDeviceName = formatted;
  return formatted;
}

@visibleForTesting
void resetCachedDeviceNameForTest([String? cached]) {
  _cachedDeviceName = cached;
}

/// This computer's name for device registration and QR sign-in requests, or a
/// generic name where unavailable (web).
String localDeviceName() {
  final cached = _cachedDeviceName;
  if (cached != null && cached.isNotEmpty) return cached;
  return formatDeviceName(impl.hostName(), localPlatform(), stripDomain: true);
}

/// Platform name the server expects for this installation.
String localPlatform() => kIsWeb
    ? 'web'
    : switch (defaultTargetPlatform) {
        TargetPlatform.macOS => 'macos',
        TargetPlatform.windows => 'windows',
        TargetPlatform.android => 'android',
        TargetPlatform.iOS => 'ios',
        _ => 'linux',
      };
