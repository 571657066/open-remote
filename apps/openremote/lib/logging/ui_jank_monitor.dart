// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:collection';
import 'dart:math';

typedef _Frame = ({
  int at,
  int build,
  int raster,
  int total,
  int overhead,
  bool jank,
  String phase,
  String route,
});

class UiJankMonitor {
  UiJankMonitor({this.onBurst});
  final void Function(Map<String, Object>)? onBurst;

  final _frames = ListQueue<_Frame>();
  final _slow = ListQueue<_Frame>();
  int? _last;
  String phase = 'launch';
  String route = 'main';
  final _age = Stopwatch()..start();

  void _trim(int at) {
    while (_frames.isNotEmpty && at - _frames.first.at > 60000) {
      _frames.removeFirst();
    }
    while (_slow.isNotEmpty && at - _slow.first.at > 2000) {
      _slow.removeFirst();
    }
  }

  bool sample(
    int at,
    int build,
    int raster,
    int total,
    int overhead,
    double hz,
  ) {
    _age.reset();
    _trim(at);
    final jank = total > max(50000, 3000000 / (hz > 0 ? hz : 60));
    final f = (
      at: at,
      build: build,
      raster: raster,
      total: total,
      overhead: overhead,
      jank: jank,
      phase: phase,
      route: route,
    );
    _frames.add(f);
    if (!jank && total < 250000) return false;
    _slow.add(f);
    if ((_slow.length < 4 && total < 250000) ||
        (_last != null && at - _last! < 2000)) {
      return false;
    }
    _last = at;
    onBurst?.call({
      'count': _slow.length,
      'phase': phase,
      'window': route,
      'maxBuildMs': _slow.map((e) => e.build).reduce(max) ~/ 1000,
      'maxRasterMs': _slow.map((e) => e.raster).reduce(max) ~/ 1000,
      'maxTotalMs': _slow.map((e) => e.total).reduce(max) ~/ 1000,
    });
    return true;
  }

  Map<String, Object> summary() {
    if (_frames.isNotEmpty) _trim(_frames.last.at + _age.elapsedMilliseconds);
    final build = _frames.map((e) => e.build).toList()..sort();
    final raster = _frames.map((e) => e.raster).toList()..sort();
    final worst = _frames.toList()..sort((a, b) => b.total.compareTo(a.total));
    double p(List<int> values, int percent) => values.isEmpty
        ? 0
        : values[(values.length * percent / 100).ceil() - 1] / 1000;
    return {
      'frames': _frames.length,
      'jank': _frames.where((e) => e.jank).length,
      'p95BuildMs': p(build, 95),
      'p99BuildMs': p(build, 99),
      'p95RasterMs': p(raster, 95),
      'p99RasterMs': p(raster, 99),
      'worst': [
        for (final f in worst.take(10))
          {
            'atMs': f.at,
            'totalMs': f.total / 1000,
            'buildMs': f.build / 1000,
            'rasterMs': f.raster / 1000,
            'vsyncMs': f.overhead / 1000,
            'phase': f.phase,
            'window': f.route,
          },
      ],
    };
  }
}
