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
import 'dart:convert';
import 'dart:io';

import 'http_client_io.dart';

/// Keeps this device online on the account: a WebSocket to
/// `/api/account/presence` that registers the device and stays open (the
/// server pings it). Reconnects with backoff until [close].
class PresenceConnection {
  PresenceConnection._(this._origin, this._token, this._device, this._isPrivateHost, this._proxy, this._onState, this._onDevicesChanged, this._onListApps, this._onDeviceTool, this._onDisplayInvite, this._displayReady, this._refreshDevice, this._onDeviceUpdate, this._onNotificationsChanged, {bool replacing = false}) : _registered = replacing {
    unawaited(_run());
  }

  final Uri _origin;
  final String _token;
  final Map<String, Object> _device;
  final bool Function(String host) _isPrivateHost;
  final ProxySettings _proxy;
  final void Function(bool online)? _onState;
  final void Function()? _onDevicesChanged;
  final void Function(String requestId)? _onListApps;
  final void Function(Object? tool)? _onDeviceTool;
  final void Function(Object? update)? _onDeviceUpdate;
  final void Function()? _onNotificationsChanged;
  final Future<Map<String, Object>> Function()? _refreshDevice;
  final void Function(Object? invite)? _onDisplayInvite;
  bool _displayReady;
  bool _displaySupported = false;
  bool _lanBusy = false, _canReportLanBusy = false;
  WebSocket? _socket;
  bool _closed = false;
  bool _registered;

  PresenceConnection reconnect() {
    close();
    return PresenceConnection._(_origin, _token, _device, _isPrivateHost, _proxy,
        _onState, _onDevicesChanged, _onListApps, _onDeviceTool, _onDisplayInvite,
        _displayReady, _refreshDevice, _onDeviceUpdate, _onNotificationsChanged,
        replacing: true).._lanBusy = _lanBusy;
  }

  Future<void> _run() async {
    var delay = const Duration(milliseconds: 500);
    final url = _origin.replace(scheme: _origin.scheme == 'https' ? 'wss' : 'ws', path: '/api/account/presence');
    final http = HttpClient()
      ..findProxy = (uri) => resolveHttpProxy(uri, _isPrivateHost, _proxy);
    while (!_closed) {
      var ready = false;
      try {
        final device = _registered && _refreshDevice != null ? await _refreshDevice() : _device;
        if (_closed) break;
        final socket = await WebSocket.connect(url.toString(),
                headers: {'Authorization': 'Bearer $_token'}, customClient: http)
            .timeout(const Duration(seconds: 10));
        if (_closed) {
          await socket.close();
          break;
        }
        _socket = socket;
        socket.pingInterval = const Duration(seconds: 5);
        socket.add(jsonEncode({'kind': 'register', 'device': device,
          if (_registered) 'replacePresence': true,
        }));
        _registered = true;
        await for (final message in socket) {
          if (_closed) break;
          final m = message is String ? jsonDecode(message) : null;
          if (m is! Map) continue;
          switch (m['kind']) {
            case 'ready':
              ready = true;
              delay = const Duration(milliseconds: 500);
              _displaySupported = m['displayReady'] == true;
              _sendDisplayReady();
              _canReportLanBusy = m['lanBusySupported'] == true;
              if (_lanBusy) _sendLanBusy();
              _onState?.call(true);
            case 'list-apps':
              final id = m['requestId'];
              if (ready && !_closed && id is String) _onListApps?.call(id);
            case 'device-tool':
              if (ready && !_closed) _onDeviceTool?.call(m['tool']);
            case 'device-update':
              if (ready && !_closed) _onDeviceUpdate?.call(m['update']);
            case 'display-invite':
              if (ready && !_closed && _displayReady) _onDisplayInvite?.call(m['displayInvite']);
            case 'devices': // a device of the account came, went or changed
              _onDevicesChanged?.call();
            case 'notifications': // server-wide admin notification pushed or deleted
              _onNotificationsChanged?.call();
          }
        }
      } catch (_) {
        // Server down, signed out elsewhere, or the device still registered
        // from a previous connection: try again later.
      }
      if (ready && !_closed) _onState?.call(false);
      _socket = null;
      _displaySupported = false;
      _canReportLanBusy = false;
      if (_closed) break;
      await Future<void>.delayed(delay);
      delay = delay * 2 > const Duration(seconds: 30) ? const Duration(seconds: 30) : delay * 2;
    }
    http.close(force: true);
  }

  void setLanBusy(bool busy) {
    if (_lanBusy == busy) return;
    _lanBusy = busy;
    _sendLanBusy();
  }

  void _sendLanBusy() {
    final socket = _socket;
    if (_closed || !_canReportLanBusy || socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode({'kind': 'lan-busy', 'lanBusy': _lanBusy}));
  }

  void setDisplayReady(bool ready) {
    if (_displayReady == ready) return;
    _displayReady = ready;
    _sendDisplayReady();
  }

  void _sendDisplayReady() {
    final socket = _socket;
    if (_closed || !_displaySupported || _onDisplayInvite == null ||
        socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode({'kind': 'display-ready', 'displayReady': _displayReady}));
  }

  void close() {
    _closed = true;
    unawaited(_socket?.close());
  }
}

PresenceConnection? openPresence(Uri origin, String token, Map<String, Object> device,
        bool Function(String host) isPrivateHost, ProxySettings proxy, void Function(bool online)? onState, void Function()? onDevicesChanged, void Function(String requestId)? onListApps,
        void Function(Object? tool)? onDeviceTool, void Function(Object? invite)? onDisplayInvite, bool displayReady,
        Future<Map<String, Object>> Function()? refreshDevice, [void Function(Object?)? onDeviceUpdate, void Function()? onNotificationsChanged]) =>
    PresenceConnection._(origin, token, device, isPrivateHost, proxy, onState, onDevicesChanged, onListApps, onDeviceTool, onDisplayInvite, displayReady, refreshDevice, onDeviceUpdate, onNotificationsChanged);
