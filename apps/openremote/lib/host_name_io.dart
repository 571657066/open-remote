// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:io';

import 'package:openremote_native/openremote_native.dart';

import 'host_name.dart';

String hostName() {
  if (Platform.isLinux) {
    final fromFiles = _linuxHostNameSync();
    if (fromFiles != null) return fromFiles;
  }
  try {
    return Platform.localHostname;
  } catch (_) {
    return '';
  }
}

Future<({String name, bool stripDomain})?> resolveHostName(
  String platform,
) async {
  if (platform == 'macos' || platform == 'windows' ||
      platform == 'ios' || platform == 'android') {
    final nativeName = await OpenRemoteNative.computerName();
    if (nativeName != null && nativeName.trim().isNotEmpty) {
      return (name: nativeName.trim(), stripDomain: false);
    }
    return null;
  }
  if (platform == 'linux') {
    final pretty = _readPrettyHostname();
    if (pretty != null) {
      return (name: pretty, stripDomain: false);
    }
    final etc = _readEtcHostname();
    if (etc != null) {
      return (name: etc, stripDomain: true);
    }
    return null;
  }
  return null;
}

String? _linuxHostNameSync() => _readPrettyHostname() ?? _readEtcHostname();

String? _readPrettyHostname([String path = '/etc/machine-info']) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    return parseMachineInfoPrettyHostname(file.readAsStringSync());
  } catch (_) {
    return null;
  }
}

String? _readEtcHostname([String path = '/etc/hostname']) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    for (final rawLine in file.readAsStringSync().split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isNotEmpty && !line.startsWith('#')) return line;
    }
  } catch (_) {}
  return null;
}
