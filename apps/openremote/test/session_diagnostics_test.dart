// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/session_diagnostics.dart';

void main() {
  test('startup trace separates clocks, first route and surface callback', () {
    final d = SessionDiagnostics()
      ..mark('viewerStart')
      ..event({'kind': 'startup-stage', 'stage': 'first_video_rtp', 'elapsedMs': 54})
      ..event({'kind': 'startup-stage', 'stage': 'first_video_rtp', 'elapsedMs': 115})
      ..event({'kind': 'startup-stage', 'stage': 'first_selected_pair', 'elapsedMs': 33})
      ..event({'kind': 'startup-stage', 'stage': 'host_gather_duration', 'elapsedMs': 23})
      ..event({'kind': 'host-startup', 'startup': {'approvalSentMs': 4, 'token': 'secret'}})
      ..event({'kind': 'route', 'route': 'direct', 'remoteAddress': 'secret'})
      ..event({'kind': 'route', 'route': 'relay'})
      ..event({'kind': 'video-output-first'});
    final initial = d.startupTrace();
    d.event({'kind': 'video-surface-first'});
    final trace = d.startupTrace();
    expect(initial['appMs'], isNot(contains('firstSurfaceCallback')));
    expect(trace['appMs'], contains('firstSurfaceCallback'));
    expect(trace['coreMs'], {'first_video_rtp': 54, 'first_selected_pair': 33});
    expect(trace['deliveredMs'], contains('first_video_rtp'));
    expect(trace['durationMs'], {'host_gather_duration': 23});
    expect(trace['hostMs'], {'approvalSentMs': 4});
    expect((trace['route'] as Map)['route'], 'direct');
    expect(jsonEncode(trace), isNot(contains('secret')));
  });

  test('input diagnostics show which stage rejected the action', () {
    final diagnostics = SessionDiagnostics()
      ..inputAttempt('click', true)
      ..inputAttempt('wheel', false)
      ..requestVideoFormat()
      ..event({
        'kind': 'viewer-input-diagnostics',
        'viewerInput': {
          'received': 1,
          'sent': 1,
          'text': 'secret payload',
          'x': 0.123456,
          'y': 0.654321,
        },
      })
      ..event({
        'kind': 'host-input-diagnostics',
        'hostInput': {
          'received': 1,
          'forwarded': 0,
          'fenced': 1,
          'switching': true,
          'native': {'injectorReady': true, 'toInjector': 0, 'key': 'KeyA'},
        },
      });
    final encoded = diagnostics.report(
      viewerPlatform: 'ios',
      hostPlatform: 'macos',
    );
    final report = jsonDecode(encoded) as Map<String, Object?>;
    expect(report['appInputAttempts'], {'click': 1, 'wheelBlocked': 1});
    final samples = report['samples'] as List<dynamic>;
    expect(samples.map((sample) => sample['type']), [
      'videoFormatRequested',
      'viewerInput',
      'hostInput',
    ]);
    expect(samples.last['fenced'], 1);
    expect(samples.last['native'], {'injectorReady': true, 'toInjector': 0});
    expect(encoded, isNot(contains('secret payload')));
    expect(encoded, isNot(contains('KeyA')));
    expect(encoded, isNot(contains('0.123456')));
    expect(encoded, isNot(contains('0.654321')));
  });

  test('diagnostics retain bounded samples and exclude connection details', () {
    final diagnostics = SessionDiagnostics()
      ..event({
        'kind': 'startup-stage',
        'stage': 'answer_sent',
        'elapsedMs': 15,
      })
      ..event({
        'kind': 'host-startup',
        'startup': {
          'captureReadyMs': 20,
          'firstEncodedMs': 35,
          'token': 'secret',
        },
      })
      ..event({'kind': 'video-output-first'});
    for (var i = 0; i < 390; i++) {
      diagnostics.event({
        'kind': 'route',
        'route': 'relay',
        'localRelayProtocol': 'udp',
        'videoFps': i,
        'rtt': 12,
        'loss': double.nan,
        'remoteAddress': '192.0.2.5',
      });
    }
    diagnostics.event({
      'kind': 'local-frame-stats',
      'outputFps': 23.4,
      'largestOutputGapMs': 250,
      'frameLatencyMs': 24.5,
      'frameLatencyErrorMs': 2,
      'frameLatencySource': 'c',
      'frameLatencyEndpoint': 'callback',
      'receiveIntervalMs': 7.5,
    });
    final encoded = diagnostics.report(
      viewerPlatform: 'android',
      hostPlatform: 'windows',
    );
    final report = jsonDecode(encoded) as Map<String, dynamic>;
    expect(report['viewerCoreMsSinceConnectCommand'], {'answer_sent': 15});
    expect(report['hostMsSinceRequestReceived'], {
      'captureReadyMs': 20,
      'firstEncodedMs': 35,
    });
    expect(report['appMs'], contains('firstPlatformVideoOutput'));
    final samples = report['samples'] as List<dynamic>;
    expect(samples, hasLength(360));
    expect(samples.first['videoFps'], 31);
    expect(samples.last['largestOutputGapMs'], 250);
    expect(samples.last['frameLatencyMs'], 24.5);
    expect(samples.last['frameLatencyErrorMs'], 2);
    expect(samples.last['frameLatencySource'], 'c');
    expect(samples.last['frameLatencyEndpoint'], 'callback');
    expect(samples.last['receiveIntervalMs'], 7.5);
    expect(encoded, isNot(contains('192.0.2.5')));
    expect(encoded, isNot(contains('secret')));
  });
}
