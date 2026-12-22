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

import 'dart:io';

typedef Emit = void Function(String event, Map<String, Object> fields);

const codecs = {
  'h264',
  'h265',
  'h265-hdr',
  'h265-444',
  'av1',
  'rgb',
  'unknown',
};
const codecSettings = {...codecs, 'auto', 'normal'};
const backends = {
  'nvenc-sdk',
  'amf',
  'ffmpeg-amf',
  'ffmpeg-nvenc',
  'ffmpeg-qsv',
  'mft',
  'software',
  'videotoolbox',
  'mediacodec',
  'vaapi',
  'd3d11',
  'hardware',
  'unknown',
};
const candidates = {'host', 'srflx', 'prflx', 'relay', 'unknown'};
const permissions = {
  'granted',
  'denied',
  'pending',
  'unknown',
  'na',
  'restricted',
  'prompt',
};
const sessionEnums = <String, Set<String>>{
  'role': {'host', 'viewer'},
  'codec': codecs,
  'encoder': backends,
  'decoder': backends,
  'local': candidates,
  'remote': candidates,
  'proto': {'tcp', 'udp', 'unknown'},
  'turn': {'udp', 'tcp', 'tls'},
  'family': {'v4', 'v6', 'unknown'},
  'why': {
    'local_close',
    'remote_close',
    'signal_lost',
    'worker_exit',
    'error',
    'timeout',
    'cancelled',
    'setup_failed',
    'initial',
    'pair_change',
    'ice_restart',
    'peer_switch',
    'network_change',
    'rebuild',
    'unknown',
  },
  'side': {'local', 'peer'},
  'os': {'macos', 'windows', 'linux', 'android', 'ios', 'unknown'},
  'screen': permissions,
  'input': permissions,
  'mic': permissions,
  'state': {
    'screen_off',
    'screen_on',
    'offline',
    'online',
    'changed',
    'wifi',
    'sleep',
    'wake',
    'low',
    'normal',
    'thermal',
    'plug',
    'unplug',
    'created',
    'removed',
    'mode',
    'initial',
    'restart',
    'failed',
    'started',
    'denied',
    'background',
    'foreground',
  },
  'source': {'sck', 'wgc', 'dxgi', 'gdi'},
};
const sessionNumbers = {
  'durationMs',
  'fps100',
  'output100',
  'out50m100',
  'out100m100',
  'send50m100',
  'send100m100',
  'kbps',
  'lossBp',
  'rtt50',
  'rtt95',
  'w',
  'h',
  'atMs',
  'code',
  'fallbackMs',
  'refreshMilliHz',
  'screens',
  'virtual',
  'level',
  'build',
  'appMajor',
  'appMinor',
  'appPatch',
  'osMajor',
  'osMinor',
  'osPatch',
  'osBuild',
};
const diagnosticEvents = {
  'session_summary',
  'route_change',
  'versions',
  'permissions',
  'capture_change',
  'display_change',
  'network_change',
  'power_change',
};
Map<String, Object> safeFields(Map data) => {
  for (final key in sessionNumbers)
    if (data[key] case final int v when v >= -2147483648 && v <= 4294967295)
      key: v,
  for (final entry in sessionEnums.entries)
    if (entry.value.contains(data[entry.key]))
      entry.key: data[entry.key] as String,
};

// Parse bounded components only. A fourth dotted component is not a version
// here: neither IP literals nor arbitrary vendor strings are copied through.
Map<String, Object> versionFields(
  Object? platform,
  Object? app,
  Object? build,
  Object? os,
) {
  final name = platform is String ? platform.toLowerCase() : 'unknown';
  final result = <String, Object>{
    'os': sessionEnums['os']!.contains(name) ? name : 'unknown',
  };
  final a = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,4})(?:\+(\d{1,5}))?$')
      .firstMatch(app is String ? app : '');
  // Never parse opaque build labels or the numerals inside a token.
  final o = RegExp(
    r'^(?:(?:macOS|iOS|Android|Windows|Linux|Ubuntu|Debian|Fedora|Mint) +)?(?:Version +)?(\d{1,3})(?:\.(\d{1,3})(?:\.(\d{1,5}))?)?(?= |$|-)',
    caseSensitive: false,
  ).firstMatch(os is String ? os : '');
  for (final (prefix, match) in [('app', a), ('os', o)]) {
    if (match == null) continue;
    for (final (i, key) in ['Major', 'Minor', 'Patch'].indexed) {
      if (match[i + 1] != null) {
        result['$prefix$key'] = int.parse(match[i + 1]!);
      }
    }
  }
  final b = a?[4] ?? build;
  if (b is String && RegExp(r'^\d{1,5}$').hasMatch(b)) {
    result['build'] = int.parse(b);
  }
  if (name == 'windows' && os is String && o != null) {
    final build = RegExp(
      r'\((?:build )?(\d{4,5})(?:\.\d{1,5})?\)$',
      caseSensitive: false,
    ).firstMatch(os);
    if (build != null) result['osBuild'] = int.parse(build[1]!);
  }
  return result;
}

String implementation(Object? value) {
  if (value is! String) return 'unknown';
  final name = value.toLowerCase();
  if (backends.contains(name)) return name;
  if (name.contains('cpu') || name.contains('software')) return 'software';
  for (final key in [
    'videotoolbox',
    'mediacodec',
    'd3d11',
    'vaapi',
    'amf',
    'mft',
  ]) {
    if (name.contains(key)) return key;
  }
  return name.contains('gpu') ? 'hardware' : 'unknown';
}

class _Mean {
  double sum = 0;
  int n = 0;
  void add(Object? value) {
    if (value is num && value.isFinite && value >= 0 && value < 100000000) {
      sum += value;
      n++;
    }
  }

  int scaled(int scale) => (sum * scale / n).round();
}

class ViewerSummary {
  ViewerSummary(this.emit, this.start);
  final Emit emit;
  final Duration start;
  final _fps = _Mean(), _output = _Mean(), _kbps = _Mean(), _loss = _Mean();
  final _rtt = <int, int>{};
  final _media = <String, Object>{};
  int? _over50, _over100;
  bool ended = false;
  String? _why;
  Object? _route, _displays, _version;
  int? _virtual, _screens;

  void rebuilding() {
    _why = "rebuild";
  }

  void observe(Map<String, Object?> e, Duration now) {
    if (ended) return;
    final kind = e['kind'];
    switch (kind) {
      case 'route':
        _fps.add(e['videoFps']);
        _kbps.add(e['videoKbps']);
        _loss.add(e['loss']);
        if (e['rtt'] case final int ms when ms > 0 && ms <= 60000) {
          _rtt[ms] = (_rtt[ms] ?? 0) + 1;
        }
        final local = e['localCandidateType'],
            remote = e['remoteCandidateType'];
        if (!candidates.contains(local) || !candidates.contains(remote)) return;
        final address = e['localAddress'];
        final family = address is String
            ? InternetAddress.tryParse(address)?.type
            : null;
        final fields = safeFields({
          'local': local,
          'remote': remote,
          'proto': e['routeProtocol'],
          'turn': e['localRelayProtocol'],
          'family': family == InternetAddressType.IPv4
              ? 'v4'
              : family == InternetAddressType.IPv6
              ? 'v6'
              : 'unknown',
        });
        final key = (
          local,
          remote,
          fields['proto'],
          fields['turn'],
          fields['family'],
        );
        if (key != _route || _why != null) {
          emit('route_change', {
            ...fields,
            'atMs': (now - start).inMilliseconds,
            'why': _route == null ? 'initial' : _why ?? 'pair_change',
          });
          _route = key;
          _why = null;
        }
      case 'state':
        if (e['state'] == 'recovering') _why = 'ice_restart';
      case 'startup-stage':
        if (e['stage'] == 'network_callback' ||
            e['stage'] == 'network_available') {
          _why = 'network_change';
          emit('network_change', {'state': 'changed'});
        }
      case 'linux-render-rate' || 'local-frame-stats':
        _output.add(e['outputFps'] ?? e['textureFps']);
        if (e['outputGapsOver50Ms'] case final int n when n >= 0) {
          _over50 = (_over50 ?? 0) + n;
        }
        if (e['outputGapsOver100Ms'] case final int n when n >= 0) {
          _over100 = (_over100 ?? 0) + n;
        }
      case 'display-list' || 'display-confirmed':
        if (e['displays'] case final List rows) {
          final virtual = rows
              .whereType<Map>()
              .where((d) => d['virtual'] == true)
              .length;
          final active =
              rows
                  .whereType<Map>()
                  .where((d) => d['id'] == e['current'])
                  .firstOrNull ??
              rows.whereType<Map>().firstOrNull;
          final fields = safeFields({
            'screens': rows.length,
            'virtual': virtual,
            'w': active?['pixelWidth'] ?? active?['width'],
            'h': active?['pixelHeight'] ?? active?['height'],
            'refreshMilliHz':
                active?['actualRefreshMilliHz'] ?? active?['refreshMilliHz'],
          });
          final key = (
            rows.length,
            virtual,
            fields['w'],
            fields['h'],
            fields['refreshMilliHz'],
          );
          if (key != _displays) {
            final state = _virtual == null
                ? 'initial'
                : virtual > _virtual!
                ? 'created'
                : virtual < _virtual!
                ? 'removed'
                : rows.length > _screens!
                ? 'plug'
                : rows.length < _screens!
                ? 'unplug'
                : 'mode';
            emit('display_change', {...fields, 'state': state});
            _displays = key;
            _screens = rows.length;
            _virtual = virtual;
          }
        }
      case 'decoder':
        _media['decoder'] = implementation(e['decoder']);
      case 'stream-health' ||
          'video-size' ||
          'quality-ready' ||
          'quality-applied' ||
          'video-applied' ||
          'codec-applied' ||
          'capture-state' ||
          'frame-stats' ||
          'accepted':
        final m = e['streamHealth'] is Map ? e['streamHealth'] as Map : e;
        if (m['width'] case final int w when w > 0 && w <= 65535) {
          _media['w'] = w;
        }
        if (m['height'] case final int h when h > 0 && h <= 65535) {
          _media['h'] = h;
        }
        if (codecs.contains(m['codec'])) _media['codec'] = m['codec'] as String;
        final encoder = implementation(m['encoderBackend'] ?? m['encoder']);
        if (encoder != 'unknown') _media['encoder'] = encoder;
        if (e['hostEnv'] case final Map env) {
          final fields = versionFields(
            env['os'],
            env['appVersion'],
            null,
            env['osVersion'],
          );
          final key = fields.toString();
          if (_version != key) {
            emit('versions', {'side': 'peer', 'role': 'host', ...fields});
            _version = key;
          }
        }
      case 'error' || 'ended':
        if (e['errorCode'] == 'session_rejoin') {
          _why = 'ice_restart';
          return;
        }
        finish(now, kind == 'error' ? 'error' : 'remote_close');
    }
  }

  void finish(Duration now, String reason) {
    if (ended) return;
    ended = true;
    final ms = (now - start).inMilliseconds.clamp(1, 4294967295);
    final sorted = _rtt.keys.toList()..sort();
    final total = _rtt.values.fold<int>(0, (a, b) => a + b);
    int percentile(int pct) {
      var n = 0;
      for (final k in sorted) {
        n += _rtt[k]!;
        if (n * 100 >= pct * total) return k;
      }
      return 0;
    }

    emit(
      'session_summary',
      safeFields({
        'role': 'viewer',
        'durationMs': ms,
        'why': reason,
        ..._media,
        if (_fps.n > 0) 'fps100': _fps.scaled(100),
        if (_output.n > 0) 'output100': _output.scaled(100),
        if (_over50 != null) 'out50m100': (_over50! * 6000000 / ms).round(),
        if (_over100 != null) 'out100m100': (_over100! * 6000000 / ms).round(),
        if (_kbps.n > 0) 'kbps': _kbps.scaled(1),
        if (_loss.n > 0) 'lossBp': _loss.scaled(100),
        if (total > 0) 'rtt50': percentile(50),
        if (total > 0) 'rtt95': percentile(95),
      }),
    );
  }
}
