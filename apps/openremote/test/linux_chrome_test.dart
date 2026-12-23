// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/remote_stats_tracker.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  test('Linux texture sampling survives route events but resets with decoder', () {
    const rates = (decode: 59.7, texture: 6.8);
    const stats = RemoteStats(fps: 60, renderRates: rates);
    expect(stats.copyWith(fps: 28).renderRates, rates);
    expect(stats.copyWith(clearDecoder: true).renderRates, isNull);
    expect(stats.fps, 60);
  });

  test('GNOME respects side, order, hidden buttons and duplicates', () {
    final (left, right) = linuxButtonGroups('close,minimize:appmenu,maximize,close');
    expect(left, ['close', 'minimize']);
    expect(right, ['maximize']);
    expect(linuxButtonGroups('appmenu:close').$2, ['close']);
    expect(linuxButtonGroups(':').$1, isEmpty);
    expect(linuxButtonGroups(':').$2, isEmpty);
    expect(linuxButtonGroups('invalid').$2, ['minimize', 'maximize', 'close']);
  });

  testWidgets('a new interval without packet data clears stale loss', (tester) async {
    var stats = const RemoteStats();
    final tracker = RemoteStatsTracker(update: (transform) => stats = transform(stats));
    tracker.applyRoute({'videoFps': 30, 'loss': 11.2});
    expect(stats.loss, 11.2);
    tracker.applyRoute({'videoFps': 1});
    expect(stats.loss, isNull);
    tracker.applyRoute({'videoFps': 30, 'loss': 0});
    expect(stats.loss, 0);
    await tester.pump(const Duration(seconds: 6));
    expect(stats.loss, isNull);
    tracker.cancelAll();
  });
}
