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

part of '../state.dart';

/// Account device list, wallpapers, quick-launch apps, and takeover actions.
extension AppStateDevices on AppState {
  Future<List<QuickLaunchApp>> _scanInstalledApps() async {
    try {
      return (await OpenRemoteNative.listInstalledApps())
          .map(QuickLaunchApp.fromNative).nonNulls.toList();
    } finally {
      _appScan = null;
    }
  }

  Future<QuickLaunchList> quickLaunchApps(MockDevice device, {bool refresh = false}) async {
    if (localServices(device.id)) {
      return QuickLaunchList('', lan.paired[device.id]!.apps);
    }
    if (connected) {
      return client.quickLaunchApps(device.id, version: refresh ? null : device.remote?.quickLaunchVersion ?? '');
    }
    final catalog = _demoCatalog(device);
    return _demoQuickLaunch[device.id] ?? QuickLaunchList('', [catalog.first]);
  }

  Future<List<QuickLaunchApp>> appCatalog(MockDevice device, {bool refresh = false}) async =>
      localServices(device.id)
      ? lan.catalog(device.id)
      : connected
      ? client.appCatalog(device.id, refresh: refresh)
      : _demoCatalog(device);

  Future<QuickLaunchList> saveQuickLaunchApps(
    MockDevice device, String version, List<QuickLaunchApp> items,
  ) async {
    if (localServices(device.id)) return lan.pinApps(device.id, items);
    if (connected) {
      return client.saveQuickLaunchApps(device.id, version, items);
    }
    return _demoQuickLaunch[device.id] = QuickLaunchList(version, List.unmodifiable(items));
  }

  List<QuickLaunchApp> _demoCatalog(MockDevice device) =>
      device.platform == ORDevicePlatform.windows
      ? const [
          QuickLaunchApp('win:0000000000000001', 'Microsoft Edge'),
          QuickLaunchApp('win:0000000000000002', 'FanControl'),
          QuickLaunchApp('win:0000000000000003', 'Visual Studio Code'),
        ]
      : const [
          QuickLaunchApp('mac:0000000000000001', 'Safari'),
          QuickLaunchApp('mac:0000000000000002', 'Preview'),
          QuickLaunchApp('mac:0000000000000003', 'Calendar'),
        ];

  /// Every 30 s: a cheap look at the wallpaper file (path and modification
  /// time); only when it changed is it re-encoded and, if the picture
  /// differs from the last upload, uploaded. The server then tells the
  /// account's other devices, which download it right away.
  Future<void> _checkWallpaper() async {
    if (!connected || !client.signedIn) return;
    final stamp = await OpenRemoteNative.wallpaperStamp();
    if (stamp == null || stamp == _wallpaperStamp) return;
    final jpeg = await OpenRemoteNative.wallpaper();
    if (jpeg == null) return; // unavailable here (solid colour, web, phone)
    final hash = Object.hashAll(jpeg);
    try {
      if (hash != _uploadedWallpaper) await client.uploadWallpaper(jpeg);
      _uploadedWallpaper = hash;
      _wallpaperStamp = stamp;
    } on ORClientFailure {
      // Not online yet or rate-limited: the next check retries.
    }
  }

  /// Since when [device] has been in a session with another device (as
  /// first seen here).
  DateTime sessionSince(MockDevice device) =>
      _sessionSince[device.id] ?? DateTime.now();

  /// Ends the session another device has with [device] (takeover); the
  /// device is ready for this one when it returns. Throws [ORClientFailure].
  Future<void> takeOver(MockDevice device) async {
    if (!connected) return;
    if (localSession(device) || sessionUnavailable(device)) {
      throw const ORClientFailure('lan_busy');
    }
    await client.takeOver(device.id);
    await refreshDevices();
  }

  /// Whether [device] is in a session with this device (as the server
  /// reports; in the demo, an open session window).
  bool controlling(MockDevice device) => useLan(device.id)
      ? _controllingId == device.id
      : connected
      ? device.inSession && device.remote?.controllerId == client.device?.id
      : _controllingId == device.id;

  /// Ends the session [device] is serving, whoever controls it.
  Future<void> disconnectDevice(MockDevice device) async {
    if (!connected || lanOnly(device.id) || useLan(device.id) ||
        localSession(device) || sessionUnavailable(device)) {
      if (_controllingId == device.id) controllingId = null;
      return;
    }
    await client.disconnect(device.id);
    await refreshDevices();
  }

  /// Renames a device on the account. Throws [ORClientFailure] with the
  /// server's message. The demo has nothing to rename.
  Future<void> renameDevice(MockDevice device, String name) async {
    if (lanOnly(device.id)) {
      lan.rename(device.id, name);
      return;
    }
    if (!connected) return;
    await client.renameDevice(device.id, name);
    await refreshDevices();
  }

  /// Deletes a device from the account, which also ends its sign-in.
  /// Deleting this device signs out here. Throws [ORClientFailure].
  Future<void> removeDevice(MockDevice device) async {
    if (lanOnly(device.id)) {
      forgetLan(device.id);
      return;
    }
    if (!connected) return;
    await client.removeDevice(device.id);
    if (device.isThis) {
      await signOut();
    } else {
      await refreshDevices();
    }
  }

  void _invalidateDirectory() {
    _lastAppliedDeviceRefresh = ++_deviceRefreshSequence;
    // Invalidate old responses immediately without claiming an outage on
    // every route change. Repeated failures must not extend this grace.
    if (_deviceSyncFailure == null) {
      _directoryGrace ??= Timer(const Duration(seconds: 5), () {
        _directoryGrace = null;
        if (_disposed || _quitting || !connected) return;
        _set(() {
          // Keep names visible after a prolonged outage, but expire every
          // capability and busy badge until a fresh response arrives.
          _remoteDevices = [
            for (final d in _remoteDevices)
              MockDevice(
                id: d.id, name: d.name, platform: d.platform, os: d.os,
                presence: ORPresence.offline, seed: d.seed, isThis: d.isThis,
              ),
          ];
          _deviceSyncFailure = const ORClientFailure(ORClientFailure.network);
        });
      });
    }
    // Keep the last successful snapshot during the bounded refresh window.
    // Sign-out and account changes still clear it.
    _notify();
    _scheduleDirectoryRetry();
  }

  void _scheduleDirectoryRetry() {
    _directoryRetry?.cancel();
    _directoryRetry = Timer(refreshingDirectory ? const Duration(milliseconds: 750) : const Duration(seconds: 3), () {
      if (!_disposed && !_quitting && connected) unawaited(refreshDevices());
    });
  }

  void _stopPolling() {
    unawaited(_pathSubscription?.cancel());
    _pathSubscription = null;
    _directoryRetry?.cancel();
    _directoryGrace?.cancel();
    _directoryGrace = null;
    _poll?.cancel();
    _poll = null;
  }

  Future<void> refreshNotifications() async {
    final session = client.session;
    if (!connected || session == null) return;
    final seq = ++_notificationsReadSeq;
    try {
      final list = await client.notifications();
      final current = client.session;
      if (_disposed ||
          seq != _notificationsReadSeq ||
          current?.server != session.server ||
          current?.token != session.token) {
        return;
      }
      _set(() => _notifications = list);
    } on ORClientFailure {
      // Older servers without /api/account/notifications or transient errors.
    }
  }

  void markNotificationRead(String id) {
    if (id.isEmpty || _readNotificationIds.contains(id)) return;
    final merged = {..._readNotificationIds, id};
    final trimmed = merged.length > 100
        ? merged.skip(merged.length - 100).toSet()
        : merged;
    _set(() => _readNotificationIds = trimmed);
    SharedPreferences.getInstance().then(
      (p) => p.setStringList(AppState._readNotificationsKey, trimmed.toList()),
      onError: (Object _) => false,
    );
  }

  void markNotificationsRead() {
    if (_notifications.isEmpty) return;
    final ids = _notifications.map((n) => n.id).toSet();
    final merged = {..._readNotificationIds, ...ids};
    if (merged.length == _readNotificationIds.length) return;
    // Cap stored IDs to avoid unbounded SharedPreferences growth.
    final trimmed = merged.length > 100
        ? merged.skip(merged.length - 100).toSet()
        : merged;
    _set(() => _readNotificationIds = trimmed);
    SharedPreferences.getInstance().then(
      (p) => p.setStringList(AppState._readNotificationsKey, trimmed.toList()),
      onError: (Object _) => false,
    );
  }

  Future<void> refreshDevices() async {
    final session = client.session;
    if (session == null) return;
    final sequence = ++_deviceRefreshSequence;

    // A pull to refresh can finish ahead of an earlier presence or poll update.
    bool acceptResult() {
      final current = client.session;
      if (_disposed ||
          sequence < _lastAppliedDeviceRefresh ||
          current?.server != session.server ||
          current?.token != session.token) {
        return false;
      }
      _lastAppliedDeviceRefresh = sequence;
      return true;
    }

    try {
      final list = await client.devices();
      AccountInfo? account;
      try {
        account = await client.account();
      } on ORClientFailure {
        // Older servers have no /api/account: keep the device list anyway.
      }
      if (!acceptResult()) return;
      final devices = [
        for (final d in list)
          MockDevice.fromRemote(d, thisId: client.device?.id),
      ];
      final local = client.device;
      if (local != null) {
        for (final d in list) {
          if (d.id == local.id && d.renamed && d.name.isNotEmpty) {
            // Preserve the user-renamed device name from the account without
            // mutating client.device identity while presence startup is in flight.
            _renamedDeviceName = d.name;
            break;
          }
        }
      }
      final now = DateTime.now();
      _sessionSince.removeWhere(
        (id, _) => !devices.any((d) => d.id == id && d.inSession),
      );
      for (final d in devices) {
        if (d.inSession) _sessionSince.putIfAbsent(d.id, () => now);
      }
      _directoryRetry?.cancel();
      _directoryGrace?.cancel();
      _directoryGrace = null;
      _covers.refresh(session, list);
      _set(() {
        _remoteDevices = devices;
        _account = account;
        _deviceSyncFailure = null;
      });
    } on ORClientFailure catch (e) {
      // A failure from an earlier path must not invalidate a newer request.
      if (e.code == ORClientFailure.network && sequence < _deviceRefreshSequence) return;
      if (e.code == ORClientFailure.superseded || !acceptResult()) return;
      if (e.code == ORClientFailure.notAuthenticated) {
        await signOut();
        return;
      }
      if (e.code == ORClientFailure.network) {
        _invalidateDirectory();
        return;
      }
      _directoryGrace?.cancel();
      _directoryGrace = null;
      _set(() => _deviceSyncFailure = e);
    }
  }
}
