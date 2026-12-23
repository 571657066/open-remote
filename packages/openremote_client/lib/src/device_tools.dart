// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
