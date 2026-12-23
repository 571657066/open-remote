// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

part of '../openremote_client.dart';

final _quickAppId = RegExp(r'^(mac|win):[a-f0-9]{16,32}$');
final _quickIconHash = RegExp(r'^[a-f0-9]{16,64}$');
const _quickIconLimit = 24 * 1024;
const _catalogLimit = 6 * 1024 * 1024;
const maxQuickLaunchApps = 32;

class QuickLaunchApp {
  const QuickLaunchApp(this.appId, this.name, {this.iconHash, this.iconPng});

  final String appId, name;
  final String? iconHash;
  final Uint8List? iconPng;

  /// Catalog entries from the desktop plugin carry typed PNG bytes.
  static QuickLaunchApp? fromNative(Object? value) =>
      _parse(value, native: true);

  static QuickLaunchApp? _parse(Object? value, {bool native = false}) {
    if (value is! Map) return null;
    final id = value['appId'], name = value['name'];
    final hash = value['iconHash'], encoded = value['iconPng'];
    if (id is! String ||
        !_quickAppId.hasMatch(id) ||
        name is! String ||
        name.trim().isEmpty ||
        name.runes.length > 80) {
      return null;
    }
    Uint8List? png;
    if (native && encoded is Uint8List) {
      png = encoded;
    } else if (encoded is String &&
        encoded.length <= _quickIconLimit * 4 ~/ 3) {
      try {
        png = base64Decode(encoded);
      } on FormatException {
        // A damaged icon can be replaced with the generic app icon.
      }
    }
    return QuickLaunchApp(
      id,
      name,
      iconHash: hash is String && _quickIconHash.hasMatch(hash) ? hash : null,
      iconPng: png != null && png.length <= _quickIconLimit ? png : null,
    );
  }
}

class QuickLaunchList {
  const QuickLaunchList(this.version, this.items);

  final String version;
  final List<QuickLaunchApp> items;
}

extension OpenRemoteQuickLaunch on OpenRemoteClient {
  String _quickDevicePath(String deviceId) {
    if (!_idPattern.hasMatch(deviceId)) {
      throw const ORClientFailure(ORClientFailure.invalidRequest);
    }
    return '/api/account/devices/$deviceId';
  }

  List<QuickLaunchApp> _parseApps(Object? values, int limit) {
    if (values is! List || values.length > limit) {
      throw const ORClientFailure(ORClientFailure.invalidResponse);
    }
    return List.unmodifiable(values.map(QuickLaunchApp._parse).nonNulls);
  }

  Future<List<QuickLaunchApp>> appCatalog(
    String deviceId, {
    bool refresh = false,
  }) async {
    final generation = _generation;
    final (_, body) = await _send(
      'GET',
      '${_quickDevicePath(deviceId)}/apps',
      token: _requireToken(),
      query: refresh ? 'refresh=1' : null,
      responseLimit: _catalogLimit,
    );
    _checkQuickGeneration(generation);
    final result = OpenRemoteClient._decode(body);
    return _parseApps(result is Map ? result['apps'] : null, 500);
  }

  Future<QuickLaunchList> quickLaunchApps(
    String deviceId, {
    String? version,
  }) async {
    final cached = _quickLaunch[deviceId];
    if (version != null && cached?.version == version) return cached!;
    return _requestQuickLaunch('GET', deviceId);
  }

  Future<QuickLaunchList> saveQuickLaunchApps(
    String deviceId,
    String version,
    List<QuickLaunchApp> items,
  ) => _requestQuickLaunch(
    'PUT',
    deviceId,
    json: {
      'version': version,
      'items': [
        for (final app in items) {'appId': app.appId},
      ],
    },
  );

  Future<QuickLaunchList> _requestQuickLaunch(
    String method,
    String deviceId, {
    Object? json,
  }) async {
    final generation = _generation;
    final (_, body) = await _send(
      method,
      '${_quickDevicePath(deviceId)}/quick-launch',
      token: _requireToken(),
      json: json,
    );
    _checkQuickGeneration(generation);
    final result = OpenRemoteClient._decode(body);
    if (result is! Map || result['version'] is! String) {
      throw const ORClientFailure(ORClientFailure.invalidResponse);
    }
    return _quickLaunch[deviceId] = QuickLaunchList(
      result['version'] as String,
      _parseApps(result['items'], maxQuickLaunchApps),
    );
  }

  void _checkQuickGeneration(int generation) {
    if (generation != _generation)
      throw const ORClientFailure(ORClientFailure.superseded);
  }

  Future<void> _reportAppCatalog(
    String request,
    String deviceId,
    int generation,
    Future<List<QuickLaunchApp>> Function() scan,
  ) async {
    final payload = <String, Object>{'requestId': request};
    try {
      final apps = await scan();
      // Leave room for names and JSON even with 500 large icons.
      var iconBudget = 5 * 1024 * 1024;
      payload['apps'] = [
        for (final app in apps.take(500))
          {
            'appId': app.appId,
            'name': app.name,
            if (app.iconPng case final png?
                when png.length <= _quickIconLimit &&
                    (iconBudget -= (png.length + 2) ~/ 3 * 4) >= 0)
              'iconPng': base64Encode(png),
          },
      ];
    } catch (_) {
      payload['error'] = '无法扫描目标设备的应用';
    }
    if (_generation != generation || device?.id != deviceId) return;
    try {
      await _send(
        'POST',
        '${_quickDevicePath(deviceId)}/apps/catalog',
        token: _requireToken(),
        json: payload,
      );
    } on ORClientFailure {
      // The querying controller reports the server's timeout when this device disconnects.
    }
  }

  Future<Uint8List?> quickLaunchIcon(String deviceId, String hash) async {
    if (!_quickIconHash.hasMatch(hash)) return null;
    final key = '$deviceId/$hash';
    if (_quickLaunchIcons.length >= 512 &&
        !_quickLaunchIcons.containsKey(key)) {
      _quickLaunchIcons.remove(_quickLaunchIcons.keys.first);
    }
    final future = _quickLaunchIcons.putIfAbsent(
      key,
      () => _readQuickIcon(deviceId, hash),
    );
    final bytes = await future;
    if (bytes == null && identical(_quickLaunchIcons[key], future))
      _quickLaunchIcons.remove(key);
    return bytes;
  }

  Future<Uint8List?> _readQuickIcon(String deviceId, String hash) {
    final origin = _origin;
    final token = _token;
    if (origin == null || token == null) return Future.value(null);
    return _fetchBinary(
      origin: origin,
      path: '${_quickDevicePath(deviceId)}/quick-launch/icons/$hash',
      token: token,
      accept: 'image/png',
      limit: _quickIconLimit,
      generation: _generation,
    );
  }
}
