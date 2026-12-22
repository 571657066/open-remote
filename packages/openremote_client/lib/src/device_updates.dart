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

const controlProtocolVersion = 1;
final _softwareVersion = RegExp(
  r'^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$',
);

bool appVersionBelow(String? current, String? minimum) {
  if (current == null ||
      minimum == null ||
      !_softwareVersion.hasMatch(current) ||
      !_softwareVersion.hasMatch(minimum)) {
    return false;
  }
  final left = current.split('.').map(int.parse).toList();
  final right = minimum.split('.').map(int.parse).toList();
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return left[i] < right[i];
  }
  return false;
}

class DeviceSoftware {
  const DeviceSoftware({
    this.version,
    this.build,
    this.protocol = 0,
    this.canUpdate = false,
    this.autoUpdate = false,
    this.updateFailed = false,
  });

  final String? version, build;
  final int protocol;
  final bool canUpdate, autoUpdate, updateFailed;

  static DeviceSoftware? fromJson(Map value) {
    final version = value['appVersion'];
    if (version is! String || !_softwareVersion.hasMatch(version)) return null;
    final build = value['appBuild'];
    return DeviceSoftware(
      version: version,
      build: build is String && build.length <= 32 ? build : null,
      protocol: value['protocol'] is int ? value['protocol'] as int : 0,
      canUpdate: value['canUpdate'] == true,
      autoUpdate: value['autoUpdate'] == true,
    );
  }

  Map<String, Object> toJson() => {
    'appVersion': ?version,
    'appBuild': ?build,
    'protocol': protocol,
    if (canUpdate) 'canUpdate': true,
    if (autoUpdate) 'autoUpdate': true,
    if (updateFailed) 'updateFailed': true,
  };
}

class ServerCompatibility {
  const ServerCompatibility(
    this.version,
    this.protocol,
    this.minimumController,
    this.minimumHost,
    this.forceHostUpdate,
  );

  final String? version, minimumController, minimumHost;
  final int protocol;
  final bool forceHostUpdate;

  static ServerCompatibility? fromJson(Object? json) {
    if (json is! Map || json['protocol'] is! int) return null;
    String? field(String key) {
      final value = json[key];
      return value is String && value.isNotEmpty && value.length <= 32
          ? value
          : null;
    }

    return ServerCompatibility(
      field('serverVersion'),
      json['protocol'] as int,
      field('minimumController'),
      field('minimumHost'),
      json['forceHostUpdate'] == true,
    );
  }
}

class DeviceUpdateJob {
  const DeviceUpdateJob(
    this.id,
    this.phase, {
    this.minimum,
    this.version,
    this.error,
    this.progress,
    this.restartAt,
    this.requester,
    this.forced = false,
  });

  final String id, phase;
  final String? minimum, version, error, requester;
  final int? progress, restartAt;
  final bool forced;

  bool get active =>
      const {'requested', 'downloading', 'restarting'}.contains(phase);

  static DeviceUpdateJob? fromJson(Object? json) {
    if (json is! Map ||
        json['id'] is! String ||
        !_idPattern.hasMatch(json['id'] as String) ||
        !const {
          'requested',
          'downloading',
          'restarting',
          'complete',
          'failed',
        }.contains(json['phase'])) {
      return null;
    }
    String? field(String key) =>
        json[key] is String ? json[key] as String : null;
    final requester = json['requester'];
    return DeviceUpdateJob(
      json['id'] as String,
      json['phase'] as String,
      minimum: field('minimum'),
      version: field('version'),
      error: field('error'),
      requester: requester is Map && requester['name'] is String
          ? requester['name'] as String
          : null,
      progress: json['progress'] is int
          ? (json['progress'] as int).clamp(0, 100).toInt()
          : null,
      restartAt: json['restartAt'] is int ? json['restartAt'] as int : null,
      forced: json['forced'] == true,
    );
  }
}

class DeviceUpdateStatus {
  const DeviceUpdateStatus(
    this.policy,
    this.version,
    this.build,
    this.protocol,
    this.canUpdate,
    this.automatic,
    this.job,
  );

  final ServerCompatibility policy;
  final String? version, build;
  final int protocol;
  final bool canUpdate, automatic;
  final DeviceUpdateJob? job;
}

extension DeviceUpdates on OpenRemoteClient {
  Future<ServerCompatibility?> compatibility() async {
    final generation = _generation;
    try {
      final (_, body) = await _send('GET', '/api/compatibility');
      if (generation != _generation) return null;
      return ServerCompatibility.fromJson(OpenRemoteClient._decode(body));
    } on ORClientFailure catch (error) {
      if (error.code == 'http_404') return null;
      rethrow;
    }
  }

  Future<DeviceUpdateStatus?> deviceUpdateStatus(
    String id, {
    String? sessionToken,
  }) async {
    if (!_idPattern.hasMatch(id)) return null;
    final generation = _generation;
    try {
      final (_, body) = await _send(
        'GET',
        '/api/account/devices/$id/update',
        token: sessionToken ?? _requireToken(),
      );
      if (generation != _generation) return null;
      final json = OpenRemoteClient._decode(body);
      if (json is! Map) return null;
      final policy = ServerCompatibility.fromJson(json['policy']);
      if (policy == null) return null;
      String? field(String key) =>
          json[key] is String ? json[key] as String : null;
      return DeviceUpdateStatus(
        policy,
        field('version'),
        field('build'),
        json['protocol'] is int ? json['protocol'] as int : 0,
        json['online'] == true && json['canUpdate'] == true,
        json['automatic'] == true,
        DeviceUpdateJob.fromJson(json['job']),
      );
    } on ORClientFailure catch (error) {
      if (error.code == 'http_404') return null;
      rethrow;
    }
  }

  Future<DeviceUpdateJob> requestDeviceUpdate(
    String id, {
    String? sessionToken,
  }) async {
    if (!_idPattern.hasMatch(id)) {
      throw const ORClientFailure(ORClientFailure.invalidResponse);
    }
    final generation = _generation;
    final (_, body) = await _send(
      'POST',
      '/api/account/devices/$id/update',
      token: sessionToken ?? _requireToken(),
    );
    if (generation != _generation) {
      throw const ORClientFailure(ORClientFailure.superseded);
    }
    return DeviceUpdateJob.fromJson(OpenRemoteClient._decode(body)) ??
        (throw const ORClientFailure(ORClientFailure.invalidResponse));
  }

  Future<void> reportDeviceUpdate(
    String id,
    String phase, {
    int? progress,
    String? version,
    String? error,
  }) async {
    await _send(
      'PUT',
      '/api/account/device-update',
      token: _requireToken(),
      json: <String, Object>{
        'id': id,
        'phase': phase,
        'progress': ?progress,
        'version': ?version,
        'error': ?error,
      },
    );
  }
}
