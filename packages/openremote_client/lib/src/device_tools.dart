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

part of '../openremote_client.dart';

class IncomingDeviceTool {
  const IncomingDeviceTool._(
    this.id,
    this.operation, {
    this.from,
    this.port,
    this.tunnel,
    this.expires,
    this.wake,
  });

  final String id, operation;
  final String? from, tunnel;
  final int? port, expires;
  final Map<String, Object>? wake;

  static IncomingDeviceTool? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'], op = value['operation'];
    if (id is! String ||
        !_idPattern.hasMatch(id) ||
        !const {'wake', 'restart', 'shutdown', 'map', 'stream'}.contains(op)) {
      return null;
    }
    final port = value['port'],
        tunnel = value['tunnel'],
        expires = value['expires'];
    final wake = value['wake'];
    final from = value['from'];
    if ((op == 'map' || op == 'stream') &&
        (port is! int || port < 1 || port > 65535))
      return null;
    if (op == 'stream' && (tunnel is! String || !_idPattern.hasMatch(tunnel)))
      return null;
    if (op != 'stream' && (expires is! int || expires <= OpenRemoteClient._now()))
      return null;
    if (op == 'wake' &&
        (wake is! Map || wake['address'] is! String || wake['mac'] is! String))
      return null;
    return IncomingDeviceTool._(
      id,
      op as String,
      from: from is Map && from['name'] is String
          ? from['name'] as String
          : null,
      port: port is int ? port : null,
      tunnel: tunnel is String ? tunnel : null,
      expires: expires is int ? expires : null,
      wake: wake is Map && wake['address'] is String && wake['mac'] is String
          ? {'address': wake['address'] as String, 'mac': wake['mac'] as String}
          : null,
    );
  }
}

class DeviceTunnelTicket {
  const DeviceTunnelTicket(this.id, this.expires);
  final String id;
  final int expires;
}

extension OpenRemoteDeviceTools on OpenRemoteClient {
  Future<DeviceTunnelTicket?> requestDeviceTool(
    String device,
    String operation, {
    int? port,
  }) async {
    if (!_idPattern.hasMatch(device)) {
      throw const ORClientFailure(ORClientFailure.invalidRequest);
    }
    final generation = _generation;
    final (status, body) = await _send(
      'POST',
      '/api/account/devices/$device/tools',
      token: _requireToken(),
      json: {'operation': operation, 'port': ?port},
      timeout: const Duration(seconds: 47),
    );
    if (generation != _generation)
      throw const ORClientFailure(ORClientFailure.superseded);
    if (operation != 'map' && status == 204) return null;
    final m = OpenRemoteClient._decode(body);
    if (operation == 'map' && status == 201 && m is Map) {
      final id = m['id'], expires = m['expires'];
      if (id is String &&
          _idPattern.hasMatch(id) &&
          expires is int &&
          expires > OpenRemoteClient._now()) {
        return DeviceTunnelTicket(id, expires);
      }
    }
    throw const ORClientFailure(ORClientFailure.invalidResponse);
  }

  Future<void> answerDeviceTool(IncomingDeviceTool tool, String stage) async {
    final generation = _generation;
    final (status, _) = await _send(
      'PUT',
      '/api/account/tools/requests/${tool.id}',
      token: _requireToken(),
      json: {'stage': stage},
    );
    if (generation != _generation)
      throw const ORClientFailure(ORClientFailure.superseded);
    if (status != 204)
      throw const ORClientFailure(ORClientFailure.invalidResponse);
  }

  Future<void> closeDeviceTunnel(DeviceTunnelTicket ticket) async {
    await _send(
      'DELETE',
      '/api/account/tools/tunnels/${ticket.id}',
      token: _requireToken(),
    );
  }
}
