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
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'http_client_stub.dart';

/// Browsers are not devices of the account. Instead of presence they listen
/// on `/api/account/events` for device changes (the first message carries
/// the token: browsers cannot set headers on a WebSocket). Reconnects with
/// backoff until [close].
class PresenceConnection {
  PresenceConnection._(this._origin, this._token, this._onState, this._onDevicesChanged, this._onNotificationsChanged) {
    _connect();
  }

  final Uri _origin;
  final String _token;
  final void Function(bool online)? _onState;
  final void Function()? _onDevicesChanged;
  final void Function()? _onNotificationsChanged;
  web.WebSocket? _socket;
  Timer? _retry;
  bool _closed = false;
  Duration _delay = const Duration(seconds: 2);

  void _connect() {
    if (_closed) return;
    final url = _origin.replace(scheme: _origin.scheme == 'https' ? 'wss' : 'ws', path: '/api/account/events');
    final socket = web.WebSocket(url.toString());
    _socket = socket;
    var ready = false;
    socket.onopen = ((web.Event _) {
      socket.send(jsonEncode({'kind': 'auth', 'token': _token}).toJS);
    }).toJS;
    socket.onmessage = ((web.MessageEvent event) {
      final data = event.data;
      final m = data.isA<JSString>() ? jsonDecode((data as JSString).toDart) : null;
      if (m is! Map) return;
      switch (m['kind']) {
        case 'ready':
          ready = true;
          _delay = const Duration(seconds: 2);
          _onState?.call(true);
          // Catch up on anything missed while disconnected.
          _onDevicesChanged?.call();
        case 'devices':
          _onDevicesChanged?.call();
        case 'notifications':
          _onNotificationsChanged?.call();
      }
    }).toJS;
    socket.onclose = ((web.CloseEvent _) {
      if (ready) _onState?.call(false);
      if (_closed || !identical(_socket, socket)) return;
      _socket = null;
      _retry = Timer(_delay, _connect);
      _delay = _delay * 2 > const Duration(seconds: 30) ? const Duration(seconds: 30) : _delay * 2;
    }).toJS;
  }

  PresenceConnection reconnect() => this;

  void setDisplayReady(bool ready) {}
  void setLanBusy(bool busy) {}

  void close() {
    _closed = true;
    _retry?.cancel();
    _socket?.close();
    _socket = null;
  }
}

PresenceConnection? openPresence(Uri origin, String token, Map<String, Object> device,
        bool Function(String host) isPrivateHost, ProxySettings proxy, void Function(bool online)? onState, void Function()? onDevicesChanged, void Function(String requestId)? onListApps,
        void Function(Object? tool)? onDeviceTool, void Function(Object? invite)? onDisplayInvite, bool displayReady,
        Future<Map<String, Object>> Function()? refreshDevice, [void Function(Object?)? onDeviceUpdate, void Function()? onNotificationsChanged]) =>
    PresenceConnection._(origin, token, onState, onDevicesChanged, onNotificationsChanged);
