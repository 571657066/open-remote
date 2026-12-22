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
