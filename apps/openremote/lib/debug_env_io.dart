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

bool debugEvents() =>
    const bool.fromEnvironment('OPENREMOTE_DEBUG_EVENTS') || Platform.environment.containsKey('OPENREMOTE_DEBUG_EVENTS');

void appendLog(String line) {
  try {
    File('${Directory.systemTemp.path}/openremote_events.log')
        .writeAsStringSync('${DateTime.now().toIso8601String()} $line\n', mode: FileMode.append);
  } catch (_) {}
}

bool skipNative() => Platform.environment.containsKey('OPENREMOTE_NO_NATIVE');

/// Debug builds: raw TCP connects, to tell a blocked LAN address from a
/// server problem (loopback is never subject to macOS Local Network rules).
Future<void> probe(List<(String, int)> targets) async {
  for (final (host, port) in targets) {
    final watch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      socket.destroy();
      appendLog('probe $host:$port ok ${watch.elapsedMilliseconds}ms');
    } catch (e) {
      appendLog('probe $host:$port failed ${watch.elapsedMilliseconds}ms $e');
    }
  }
}
