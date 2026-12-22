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

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:openremote_client/openremote_client.dart';
import 'package:path_provider/path_provider.dart';

typedef CoverSnapshot = ({
  List<RemoteDevice> devices,
  Map<String, Uint8List> images,
});

/// The server caps the directory at 64 devices and thumbnails at 96 KiB.
/// With one file per current version and a 128 KiB index this stays below 7 MiB.
class CoverCache {
  CoverCache({this.directory});
  final Directory? directory;
  Future<void> _tail = Future.value();
  String? _lastIndex;

  static String _hash(Object value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();
  static String _owner(StoredSession s) => _hash([s.server, s.user, s.token]);
  static String _file(RemoteDevice d) =>
      '${_hash([d.id, d.wallpaperVersion])}.jpg';

  // Keep logout and version changes ordered behind outstanding writes.
  Future<void> _run(Future<void> Function(Directory) action) {
    // Widget tests must never touch the installed application's cache.
    if (kIsWeb ||
        (directory == null && Platform.environment['FLUTTER_TEST'] == 'true')) {
      return Future.value();
    }
    return _tail = _tail.then((_) async {
      try {
        final root = directory ?? await getApplicationCacheDirectory();
        await action(Directory('${root.path}/device-covers-v1'));
      } catch (_) {
        // Missing plugin, evicted data, or a full disk cannot block sign-in.
        _lastIndex = null;
      }
    });
  }

  Future<CoverSnapshot?> read(StoredSession session) async {
    CoverSnapshot? result;
    await _run((dir) async {
      final index = File('${dir.path}/index.json');
      if (!await index.exists() || await index.length() > 128 * 1024) return;
      final raw = jsonDecode(await index.readAsString()) as Map;
      if (raw['owner'] != _owner(session)) return;
      final rows = raw['devices'] as List;
      if (rows.length > 64) return;
      final devices = [
        for (final row in rows)
          RemoteDevice(
            id: row['id'],
            name: row['name'],
            platform: row['platform'],
            wallpaperVersion: row['version'],
            online: false,
            busy: false,
            accepts: false,
          ),
      ];
      final images = <String, Uint8List>{};
      await Future.wait(
        devices.where((d) => d.wallpaperVersion != null).map((d) async {
          try {
            final file = File('${dir.path}/${_file(d)}');
            if (await file.length() > 96 * 1024) return;
            final data = await file.readAsBytes();
            if (data.length >= 4 &&
                data[0] == 255 &&
                data[1] == 216 &&
                data[data.length - 2] == 255 &&
                data.last == 217) {
              images[d.id] = data;
            }
          } on FileSystemException {
            // Individual thumbnails can be evicted independently.
          }
        }),
      );
      result = (devices: devices, images: images);
    });
    return result;
  }

  Future<void> update(StoredSession session, List<RemoteDevice> devices) {
    final index = jsonEncode({
      'owner': _owner(session),
      'devices': [
        for (final d in devices)
          {
            'id': d.id,
            'name': d.name,
            'platform': d.platform,
            'version': d.wallpaperVersion,
          },
      ],
    });
    if (_lastIndex == index) return _tail;
    _lastIndex = index;
    return _run((dir) async {
      await dir.create(recursive: true);
      final keep = {
        for (final d in devices)
          if (d.wallpaperVersion != null) _file(d),
      };
      if (devices.length > 64 || utf8.encode(index).length > 128 * 1024) {
        await dir.delete(recursive: true);
        return;
      }
      await for (final entry in dir.list(followLinks: false)) {
        final name = entry.uri.pathSegments.last;
        if (name != 'index.json' && !keep.contains(name)) await entry.delete();
      }
      final temp = await File('${dir.path}/index.tmp').writeAsString(index);
      await temp.rename('${dir.path}/index.json');
    });
  }

  Future<void> save(RemoteDevice device, Uint8List bytes) => _run((dir) async {
    if (device.wallpaperVersion == null || bytes.length > 96 * 1024) return;
    final temp = await File('${dir.path}/cover.tmp').writeAsBytes(bytes);
    await temp.rename('${dir.path}/${_file(device)}');
  });

  Future<void> clear() {
    _lastIndex = null;
    return _run((dir) async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
  }
}

/// Replace waiting work on a refresh, but share in-flight requests for the
/// same version. Each worker publishes its result independently.
class DeviceCovers {
  DeviceCovers(this.cache, this.fetch, this.notify);
  final CoverCache cache;
  final Future<Uint8List?> Function(RemoteDevice) fetch;
  final void Function() notify;
  final images = <String, Uint8List>{};
  final _restored = <String>{};
  final _versions = <String, String>{};
  final _active = <(int, String, String?)>{};
  final _pending = <RemoteDevice>[];
  int _epoch = 0;

  bool expects(String id) =>
      _versions.containsKey(id) && !_restored.contains(id);

  void _select(List<RemoteDevice> devices) {
    final versions = {
      for (final d in devices)
        if (d.wallpaperVersion != null) d.id: d.wallpaperVersion!,
    };
    images.removeWhere((id, _) => versions[id] != _versions[id]);
    _restored.retainAll(images.keys);
    _versions
      ..clear()
      ..addAll(versions);
  }

  void restore(CoverSnapshot snapshot) {
    _select(snapshot.devices);
    images.addAll(snapshot.images);
    _restored.addAll(snapshot.images.keys);
  }

  void refresh(StoredSession session, List<RemoteDevice> devices) {
    _select(devices);
    cache.update(session, devices);
    _pending
      ..clear()
      ..addAll(
        devices.where(
          (d) =>
              expects(d.id) &&
              !images.containsKey(d.id) &&
              !_active.contains((_epoch, d.id, d.wallpaperVersion)),
        ),
      );
    _pump();
  }

  void _pump() {
    while (_active.length < 4 && _pending.isNotEmpty) {
      final d = _pending.removeAt(0);
      final key = (_epoch, d.id, d.wallpaperVersion);
      _active.add(key);
      _download(d, key);
    }
  }

  Future<void> _download(RemoteDevice d, (int, String, String?) key) async {
    try {
      final data = await fetch(d);
      if (data == null ||
          key.$1 != _epoch ||
          _versions[d.id] != d.wallpaperVersion) {
        return;
      }
      images[d.id] = data;
      cache.save(d, data);
      notify();
    } on ORClientFailure {
      // Retry on the next successful directory refresh.
    } finally {
      _active.remove(key);
      _pump();
    }
  }

  void reset() {
    _epoch++;
    _pending.clear();
    images.clear();
    _restored.clear();
    _versions.clear();
  }
}

/// Account uploads only. Paired LAN devices use a separate transport.
class AccountWallpaperUpload {
  AccountWallpaperUpload(this._stamp, this._read, this._send);

  final Future<String?> Function() _stamp;
  final Future<Uint8List?> Function() _read;
  final Future<void> Function(Uint8List) _send;
  bool _online = false;
  bool _running = false;
  int _generation = 0;
  String? _lastStamp;
  int? _lastHash;

  set online(bool value) {
    _online = value;
    _reset();
  }

  void _reset() {
    _generation++;
    _lastStamp = null;
    _lastHash = null;
  }

  Future<void> refresh({
    required bool enabled,
    required bool Function() current,
  }) async {
    if (!enabled) {
      _reset();
      return;
    }
    final generation = _generation;
    bool allowed() => _online && generation == _generation && current();
    if (_running || !allowed()) return;
    _running = true;
    try {
      final stamp = await _stamp();
      if (stamp == null || stamp == _lastStamp || !allowed()) return;
      final jpeg = await _read();
      if (jpeg == null || !allowed()) return;
      final hash = Object.hashAll(jpeg);
      if (hash != _lastHash) await _send(jpeg);
      if (!allowed()) return;
      _lastHash = hash;
      _lastStamp = stamp;
    } on ORClientFailure {
      // Retry after the next successful directory refresh.
    } finally {
      _running = false;
    }
  }
}
