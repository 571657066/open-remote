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
