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

/// Account authentication, presence, and session lifecycle on [AppState].
extension AppStateAuth on AppState {
  /// Email + password sign-in or email-verified registration. In demo mode
  /// it just succeeds.
  Future<void> signIn(
    String email,
    String password, {
    required bool register,
    String? code,
  }) async {
    if (!connected) {
      if (!AppState.demoMode) throw const ORClientFailure(noServer);
      loggedIn = true;
      return;
    }
    await client.authenticate(email, password, register: register, code: code);
    signedIn();
  }

  /// Finishes a password sign-in that needs the second factor. Throws
  /// [ORClientFailure] for a wrong code, timeout or lock.
  Future<void> completeTwoFactor(TwoFactorChallenge challenge, String code) async {
    await client.completeTwoFactor(challenge, code);
    signedIn();
  }

  /// Turns on two-factor sign-in. The server signs out every other session
  /// and hands this app a new one, so connections restart with it.
  /// Returns the recovery codes. Throws [ORClientFailure].
  Future<List<String>> enableTwoFactor(String code) async {
    final codes = await client.enableTwoFactor(code);
    deviceTools.stop();
    _stopHost();
    _stopPolling();
    signedIn();
    return codes;
  }

  /// Call after the client gained a session (password or QR).
  void signedIn() {
    if (_quitting) return;
    _signInWrite = _saveSession();
    _notify();
    final origin = client.server;
    if (origin != null) unawaited(_readServerCompatibility(origin));
    unawaited(refreshDevices());
    unawaited(refreshNotifications());
    unawaited(refreshAssistSettings());
    unawaited(refreshFavorites());
    _stopPolling();
    bool? wasOnline;
    _pathSubscription = watchNetworkPath().listen((available) {
      AppLogger.log('network_change', {
        'state': !available ? 'offline' : wasOnline == false ? 'online' : 'changed',
      });
      wasOnline = available;
      if (_disposed || _quitting || client.session == null) return;
      _invalidateDirectory();
      if (available) {
        unawaited(refreshDevices());
        client.reconnectPresence();
      }
    });
    // The server pushes device changes over presence; polling is a fallback
    // (e.g. a server without pushes, or while presence reconnects).
    _poll = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(refreshDevices());
      unawaited(refreshNotifications());
      unawaited(refreshAssistSettings(silent: true));
      unawaited(refreshFavorites(silent: true));
    });
    // Report this device online; refresh when it comes up so it shows at once.
    _hostWanted = true;
    unawaited(_startHost());
    final filesEpoch = ++_filesEpoch;
    unawaited(_startFilesHost(filesEpoch));
    unawaited(_startTerminal());
    unawaited(_startPresence());
  }

  /// A desktop paired with a phone learns its server only after the approved
  /// login has yielded a new session for this installation.
  Future<void> acceptPairedQr(StoredSession session, Uri? previousServer) async {
    if (_disposed || _quitting || serverLocked || client.signedIn ||
        client.server != previousServer) {
      throw const ORClientFailure(ORClientFailure.superseded);
    }
    await setServer(session.server, save: false);
    if (client.signedIn || !client.restoreSession(session)) {
      throw const ORClientFailure(ORClientFailure.superseded);
    }
    signedIn();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (client.session?.token == session.token) {
        await prefs.setString(AppState._serverKey, session.server);
        await _signInWrite;
      }
    } catch (_) {
      // The account can still be used when platform storage fails.
    }
  }

  Future<void> _startPresence() async {
    final device = client.device;
    final session = client.session;
    if (device == null || session == null) return;
    final tools = deviceTools.prepare();
    final softwareReport = _softwareReport();
    final nameFuture = resolveLocalDeviceName().timeout(
      const Duration(seconds: 2),
      onTimeout: () => device.name,
    );
    final details = DeviceDetails.fromJson(
      await OpenRemoteNative.deviceDetails().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      ),
    );
    final resolvedName = _effectiveDeviceName(await nameFuture);
    final toolInterfaces = await tools;
    if (_disposed ||
        _quitting ||
        !identical(client.device, device) ||
        client.session?.token != session.token) {
      return;
    }
    final reporter = LocalDevice(
      id: device.id,
      name: resolvedName,
      platform: device.platform,
      details: details,
    );
    client.device = reporter;
    final software = await softwareReport;
    if (_disposed ||
        _quitting ||
        !identical(client.device, reporter) ||
        client.session?.token != session.token) {
      return;
    }
    client.startPresence(
      software: software,
      onDeviceUpdate: software?.canUpdate == true
          ? (job) => unawaited(_remoteUpdater.receive(job))
          : null,
      onDisplayInvite: SecondDisplay.canReceive
          ? (invite) => unawaited(secondDisplay.receive(invite))
          : null,
      displayReady: SecondDisplay.canReceive && secondDisplay.foreground,
      wakeInterfaces: toolInterfaces,
      refreshWakeInterfaces: toolInterfaces == null ? null : deviceTools.prepare,
      onDeviceTool: toolInterfaces == null
          ? null
          : (tool) => unawaited(deviceTools.handle(tool)),
      onState: (online) {
        if (_disposed || _quitting || client.session?.token != session.token) return;
        if (online) client.setLanBusy(_incoming?.local == true);
        if (!online) {
          _invalidateDirectory();
          return;
        }
        final origin = client.server;
        if (origin != null) unawaited(_readServerCompatibility(origin));
        unawaited(refreshDevices());
        unawaited(refreshNotifications());
        unawaited(refreshAssistSettings());
        unawaited(refreshFavorites());
        // Wallpaper uploads need the device online on this session.
        _wallpaperStamp = null; // re-check after every reconnect
        unawaited(_checkWallpaper());
        _wallpaperTimer ??= Timer.periodic(
          const Duration(seconds: 30),
          (_) => _checkWallpaper(),
        );
      },
      onListApps: ORRemote.supported ? () => _appScan ??= _scanInstalledApps() : null,
      onDevicesChanged: () {
        unawaited(refreshDevices());
        unawaited(refreshAssistSettings());
        unawaited(refreshFavorites());
      },
      onNotificationsChanged: () {
        unawaited(refreshNotifications());
      },
    );
  }

  Future<void> signOut() async {
    ProcessSessionWindows.closeAll(keepLocal: true);
    unawaited(closeMessageCenterWindow());
    deviceTools.stop();
    _stopHost();
    _stopPolling();
    _wallpaperTimer?.cancel();
    _wallpaperTimer = null;
    _uploadedWallpaper = null;
    _wallpaperStamp = null;
    _covers.reset();
    final cleared = _covers.cache.clear();
    if (connected) await client.signOut();
    await cleared;
    await _saveSession();
    _set(() {
      _remoteDevices = const [];
      _notifications = const [];
      _account = null;
      _deviceSyncFailure = null;
      _clearAssistState();
    });
  }
}
