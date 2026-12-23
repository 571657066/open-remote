// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:openremote_client/openremote_client.dart';

import 'release_updates.dart';

/// Handles requests on the app presence connection, independent of any video
/// session. The release and checksum always come from the app's update source.
class DeviceUpdateReceiver {
  DeviceUpdateReceiver(
    this.client,
    this.updates, {
    required this.automaticEnabled,
    required this.prepareToQuit,
    required this.notice,
  });

  final OpenRemoteClient client;
  final ReleaseUpdates updates;
  final bool Function() automaticEnabled;
  final Future<void> Function() prepareToQuit;
  final void Function(int?) notice;
  String? _active;

  Future<void> receive(DeviceUpdateJob job) async {
    final session = client.session;
    if (session == null ||
        !updates.supportsRemoteInstall ||
        job.phase != 'requested' ||
        _active != null) {
      return;
    }
    _active = job.id;
    Timer? progressTimer;
    Future<void>? progressWrite;
    bool current() =>
        client.session?.server == session.server &&
        client.session?.token == session.token;
    Future<void> fail(String reason) async {
      if (!current()) return;
      try {
        await client.reportDeviceUpdate(job.id, 'failed', error: reason);
      } on ORClientFailure {
        // The status request may already have expired or lost authorization.
      }
    }

    try {
      bool authorized() => current() && (!job.forced || automaticEnabled());
      if (!authorized()) {
        await fail('canceled');
        return;
      }
      await updates.check();
      final release = updates.release;
      if (!current()) return;
      if (updates.status == UpdateStatus.unavailable ||
          release == null ||
          appVersionBelow(release.version.toString(), job.minimum)) {
        await fail('unavailable');
        return;
      }
      await client.reportDeviceUpdate(job.id, 'downloading', progress: 0);
      var last = 0;
      progressTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        final progress = updates.downloadPercent;
        if (!current() ||
            progressWrite != null ||
            progress == null ||
            progress <= last) {
          return;
        }
        last = progress;
        progressWrite = client
            .reportDeviceUpdate(job.id, 'downloading', progress: progress)
            .catchError((Object _) {})
            .whenComplete(() => progressWrite = null);
      });
      if (!updates.canInstall) await updates.download();
      progressTimer.cancel();
      await progressWrite;
      if (!current()) return;
      if (!updates.canInstall || updates.transfer == UpdateTransfer.failed) {
        await fail(
          updates.transferError == 'update_download_failed'
              ? 'download_failed'
              : 'install_failed',
        );
        return;
      }
      if (!authorized()) {
        await fail('canceled');
        return;
      }
      await client.reportDeviceUpdate(
        job.id,
        'restarting',
        version: release.version.toString(),
      );
      for (var remaining = 5; remaining > 0; remaining--) {
        if (!authorized()) {
          await fail('canceled');
          return;
        }
        notice(remaining);
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (!authorized()) {
        await fail('canceled');
        return;
      }
      await updates.install(prepareToQuit);
      if (updates.transfer != UpdateTransfer.installing) {
        await fail('install_failed');
      }
    } catch (error) {
      debugPrint('Remote update: $error');
      await fail('install_failed');
    } finally {
      progressTimer?.cancel();
      notice(null);
      _active = null;
    }
  }
}
