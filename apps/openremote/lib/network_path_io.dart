// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
