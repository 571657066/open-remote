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
