// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/logging/export.dart';
import 'package:openremote_app/logging/session_data.dart';

const poison =
    'Bearer XYSECRET email@example.org 192.0.2.9 2001:db8::1 /sandbox/profiles/alice/file v=0 password=bad';

List<(String, Map<String, Object>)> sampleEvents() {
  final events = <(String, Map<String, Object>)>[];
  void add(String event, Map<String, Object> fields) =>
      events.add((event, fields));
  final summary = ViewerSummary(add, Duration.zero);
  add('versions', {
    'role': 'viewer',
    'side': 'local',
    ...versionFields('ios', '0.2.3', '111', 'iOS 18.2.1'),
  });
  add('permissions', {
    'role': 'viewer',
    'screen': 'na',
    'input': 'na',
    'mic': 'granted',
  });
  summary.observe({
    'kind': 'quality-ready',
    'hostEnv': {
      'os': 'windows',
      'appVersion': '0.2.3+111',
      'osVersion': 'Windows 11 (build 26100)',
      'nicName': poison,
    },
    'codec': 'h265',
    'encoderBackend': 'nvenc-sdk',
    'width': 1920,
    'height': 1080,
  }, Duration.zero);
  summary.observe({
    'kind': 'decoder',
    'decoder': 'VideoToolbox (GPU) $poison',
  }, Duration.zero);
  for (int i = 1; i <= 60; i++) {
    final t = Duration(seconds: i);
    if (i == 31) {
      add('network_change', {'state': 'online'});
      summary.observe({'kind': 'state', 'state': 'recovering'}, t);
    }
    summary.observe({
      'kind': 'route',
      'localAddress': i <= 30 ? '192.0.2.9' : '2001:db8::1',
      'localCandidateType': i <= 30 ? 'host' : 'relay',
      'remoteCandidateType': 'srflx',
      'routeProtocol': 'udp',
      if (i > 30) 'localRelayProtocol': 'tcp',
      'videoFps': 60,
      'videoKbps': i <= 30 ? 6000 : 8000,
      'loss': 0.25,
      'rtt': i,
      'sdp': poison,
    }, t);
    summary.observe({
      'kind': 'local-frame-stats',
      'outputFps': 59.5,
      'outputGapsOver50Ms': i == 30 ? 4 : 0,
      'outputGapsOver100Ms': i == 30 ? 2 : 0,
    }, t);
  }
  summary.observe({'kind': 'ended'}, const Duration(minutes: 1));
  summary.finish(const Duration(minutes: 2), 'error');
  add('session_summary', {
    'role': 'host',
    'fps100': 6000,
    'send50m100': 300,
    'send100m100': 100,
    'w': 1920,
    'h': 1080,
    'codec': 'h265',
    'encoder': 'nvenc-sdk',
    'durationMs': 60000,
    'kbps': 7200,
    'rtt50': 30,
    'rtt95': 57,
    'lossBp': 25,
    'why': 'remote_close',
  });
  add('capture_change', {
    'source': 'dxgi',
    'state': 'failed',
    'code': 2289696772,
  });
  add('capture_change', {'source': 'wgc', 'fallbackMs': 0});
  add('capture_change', {'source': 'dxgi', 'fallbackMs': 2400});
  add('capture_change', {'source': 'sck', 'state': 'restart'});
  add('display_change', {
    'state': 'created',
    'w': 1920,
    'h': 1080,
    'refreshMilliHz': 60000,
    'virtual': 1,
    'screens': 2,
  });
  add('power_change', {'state': 'thermal', 'level': 2});
  for (final step in const [
    'terminal-dial',
    'terminal-join-sent',
    'terminal-waiting',
    'terminal-request',
    'terminal-approved',
    'terminal-denied',
    'terminal-accepted',
    'terminal-offer-sent',
    'terminal-offer-received',
    'terminal-answer-sent',
    'terminal-answer-received',
    'terminal-ice-checking',
    'terminal-ice-connected',
    'terminal-ice-disconnected',
    'terminal-ice-failed',
    'terminal-channel-open',
    'terminal-setup-failed',
  ]) {
    add(step, {});
  }
  return events;
}

Bundle sampleBundle(Directory dir) {
  final events = sampleEvents();
  final lines = <String>[];
  for (final (ev, kv) in events) {
    final line = jsonEncode({
      'ts': DateTime.utc(2026, 1, 2, 0, 0, lines.length).toIso8601String(),
      'monoMs': lines.length * 1000,
      'sid': 's_00ca5e02',
      'pid': 12,
      'lvl': 'INFO',
      'mod': 'app',
      'proc': 'flutter',
      'ev': ev,
      'kv': {
        ...kv,
        'password': 'bad',
        'token': 'XYSECRET',
        'verificationCode': 123456,
        'file': 'alice',
        'cmd': 'whoami',
        'sdp': 'v=0',
      },
    });
    if (line.length > 512) throw StateError('oversize $ev');
    lines.add(line);
  }
  File('${dir.path}/app-12-20260102.jsonl').writeAsStringSync(lines.join('\n'));
  return buildBundle(dir.path, {'synthetic': true}, null);
}

void main() {
  test(
    'rejoin retains one summary and display changes contain no identity',
    () {
      final events = <(String, Map<String, Object>)>[];
      final session = ViewerSummary(
        (event, kv) => events.add((event, kv)),
        Duration.zero,
      );
      void displays(int physical, int virtual, int hz) {
        session.observe({
          'kind': 'display-list',
          'current': poison,
          'displays': [
            for (var i = 0; i < physical + virtual; i++)
              {
                'id': poison,
                'name': poison,
                'width': 1920,
                'height': 1080,
                'virtual': i >= physical,
                'refreshMilliHz': hz,
              },
          ],
        }, Duration.zero);
      }

      displays(1, 0, 60000);
      displays(1, 0, 60000);
      displays(1, 1, 60000);
      displays(1, 0, 60000);
      displays(2, 0, 60000);
      displays(1, 0, 60000);
      displays(1, 0, 120000);
      expect(events.map((e) => e.$2['state']), [
        'initial',
        'created',
        'removed',
        'plug',
        'unplug',
        'mode',
      ]);
      expect(events.toString(), isNot(contains('XYSECRET')));
      session.observe({
        'kind': 'error',
        'errorCode': 'session_rejoin',
      }, const Duration(seconds: 3));
      expect(session.ended, isFalse);
      session.observe({
        'kind': 'linux-render-rate',
        'textureFps': 30,
        'outputGapsOver50Ms': 1,
        'outputGapsOver100Ms': 0,
      }, const Duration(seconds: 20));
      session.finish(const Duration(seconds: 30), 'local_close');
      expect(events.last.$2['out50m100'], 200);
      expect(events.last.$2['output100'], 3000);
      expect(events.last.$2['out100m100'], 0);
      expect(events.where((e) => e.$1 == 'session_summary'), hasLength(1));
    },
  );

  test('viewer summary is once, output gaps are distinct from sender and route timestamps are relative', () {
    final events = sampleEvents();
    final rows = events.where((e) => e.$1 == 'session_summary').toList();
    expect(rows, hasLength(2));
    expect(rows.first.$2, {
      'role': 'viewer',
      'durationMs': 60000,
      'fps100': 6000,
      'output100': 5950,
      'out50m100': 400,
      'out100m100': 200,
      'kbps': 7000,
      'lossBp': 25,
      'rtt50': 30,
      'rtt95': 57,
      'w': 1920,
      'h': 1080,
      'codec': 'h265',
      'encoder': 'nvenc-sdk',
      'decoder': 'videotoolbox',
      'why': 'remote_close',
    });
    final routes = events.where((e) => e.$1 == 'route_change').toList();
    expect(routes, hasLength(2));
    expect(routes.first.$2['family'], 'v4');
    expect(routes.last.$2, {
      'local': 'relay',
      'remote': 'srflx',
      'proto': 'udp',
      'turn': 'tcp',
      'family': 'v6',
      'atMs': 31000,
      'why': 'ice_restart',
    });
    expect(
      jsonEncode(events.map((e) => e.$2).toList()),
      isNot(contains('XYSECRET')),
    );
  });

  test('all fields round trip, no free text or secrets in any zip member', () {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final zip = ZipDecoder().decodeBytes(sampleBundle(dir).bytes, verify: true);
    final expected = sampleEvents();
    for (final f in zip.files) {
      final text = utf8.decode(f.content as List<int>);
      expect(
        '${f.name} $text',
        isNot(
          matches(
            RegExp(
              r'XYSECRET|Bearer|@|192\.0\.2|2001:db8|profiles|alice|whoami|password|123456|sdp|v=0|token',
              caseSensitive: false,
            ),
          ),
        ),
      );
      if (!f.name.endsWith('.jsonl')) continue;
      final lines = LineSplitter.split(text).toList();
      expect(lines.length, expected.length);
      for (final (i, line) in lines.indexed) {
        final row = jsonDecode(line);
        expect(row['ev'], expected[i].$1);
        expect(row['kv'], expected[i].$2);
      }
    }
    expect(zip.files.length, 2);
    expect(
      safeFields({
        for (final key in [...sessionNumbers, ...sessionEnums.keys])
          key: poison,
      }),
      isEmpty,
    );
    expect(versionFields(poison, poison, poison, '192.0.2.9'), {
      'os': 'unknown',
    });
  });
  test('no fabricated output or RTT for a session with no samples', () {
    Map<String, Object>? value;
    ViewerSummary(
      (_, v) => value = v,
      Duration.zero,
    ).finish(const Duration(seconds: 1), 'local_close');
    expect(value, {'durationMs': 1000, 'role': 'viewer', 'why': 'local_close'});
  });
}
