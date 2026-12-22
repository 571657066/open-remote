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

/// A changed path invalidates the previous device directory, even when both
/// paths were online. Native viewer callbacks remain independent of this feed.
// A single EventChannel subscription serves the account and the LAN directory.
// Listening twice on Android replaces the native stream handler.
final _networkChanges = _watchNetworkPath();
Stream<bool> watchNetworkPath() => _networkChanges;

Stream<bool> _watchNetworkPath() {
  final feed = StreamController<bool>.broadcast();
  StreamSubscription<dynamic>? native;
  Timer? timer;
  String? last;
  bool reading = false;
  Future<void> snapshot() async {
    if (reading || !feed.hasListener) return;
    reading = true;
    try {
      final paths = [
        for (final nic in await NetworkInterface.list())
          for (final address in nic.addresses)
            if (!address.isLinkLocal) '${nic.index}/${address.address}',
      ]..sort();
      final key = paths.join(',');
      if (feed.hasListener && last != null && last != key) {
        feed.add(paths.isNotEmpty);
      }
      last = key;
    } on SocketException {
      // A failed read alone does not indicate a network change.
    } finally {
      reading = false;
    }
  }

  void fallback() {
    if (!feed.hasListener || timer != null) return;
    unawaited(snapshot());
    timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(snapshot()),
    );
  }

  feed.onListen = () {
    if (Platform.isAndroid) {
      native = const EventChannel('openremote_native/network')
          .receiveBroadcastStream()
          .listen(
            (event) {
              if (event is bool) feed.add(event);
            },
            onError: (Object _) => fallback(),
            cancelOnError: true,
          );
    } else {
      fallback();
    }
  };
  feed.onCancel = () {
    timer?.cancel();
    timer = null;
    last = null;
    unawaited(native?.cancel());
    native = null;
  };
  return feed.stream;
}
