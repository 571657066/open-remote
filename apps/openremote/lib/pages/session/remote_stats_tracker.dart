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

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'remote_models.dart';

/// Shared helper to parse `(width, height)` pairs from viewer events.
Size? sizeFromEvent(Map<String, Object?> e, String widthKey, String heightKey) {
  final w = e[widthKey];
  final h = e[heightKey];
  return w is num && h is num && w > 0 && h > 0
      ? Size(w.toDouble(), h.toDouble())
      : null;
}

/// Host replies indicating another quality/route change is still in flight.
bool isRetryableBusyError(String error) =>
    error == '上一项调整尚未完成' ||
    error == '视频设置不可用或另一项切换正在进行' ||
    error == '连接切换正在进行';

/// Prefers structured `errorCode` from Go (`quality_busy`) and falls back to
/// legacy localized messages only when `errorCode` is absent.
bool isRetryableBusyEvent(Map<String, Object?> event) {
  if (event['errorCode'] case final String code when code.isNotEmpty) {
    return code == 'quality_busy';
  }
  final error = event['error'] as String?;
  return error != null && isRetryableBusyError(error);
}

/// Owns the stats-expiry timers and route/frame-stats update logic shared
/// between desktop (`RemoteScreen`) and mobile (`PhoneSessionPage`).
class RemoteStatsTracker {
  RemoteStatsTracker({required this.update});

  final void Function(RemoteStats Function(RemoteStats) transform) update;

  Timer? _hostStatsExpiry;
  Timer? _localStatsExpiry;
  Timer? _routeStatsExpiry;
  Timer? _senderIntervalExpiry;
  Timer? _receiveIntervalExpiry;

  void applyRoute(Map<String, Object?> e) {
    double? number(String k) => (e[k] as num?)?.toDouble();
    final routeRtt = e['rtt'];
    update(
      (s) => s.copyWith(
        clearRtt: true,
        // A quiet interval has no denominator. Do not keep displaying an
        // earlier burst of packet loss as though it were measured now.
        clearLoss: true,
        clearHostFrameStats:
            s.route != null && e['route'] != null && s.route != e['route'],
        clearLocalFrameStats:
            s.route != null && e['route'] != null && s.route != e['route'],
        rtt:
            routeRtt is num &&
                routeRtt.isFinite &&
                routeRtt >= 0 &&
                routeRtt < 10000
            ? routeRtt.toInt()
            : null,
        fps: number('videoFps'),
        kbps: number('videoKbps'),
        loss: number('loss'),
        route: e['route'] as String?,
        protocol: (e['localRelayProtocol'] ?? e['routeProtocol']) as String?,
        localType: e['localCandidateType'] as String?,
        remoteType: e['remoteCandidateType'] as String?,
        address: e['remoteAddress'] as String?,
      ),
    );
    _routeStatsExpiry?.cancel();
    _routeStatsExpiry = Timer(const Duration(seconds: 5), () {
      update((s) => s.copyWith(clearRtt: true, clearLoss: true));
    });
  }

  void applyHostFrameStats(
    Map<String, Object?> e, {
    required bool displaysBusy,
  }) {
    if (displaysBusy) {
      _hostStatsExpiry?.cancel();
      update((s) => s.copyWith(clearHostFrameStats: true));
      return;
    }
    update((s) => s.applyHostFrameStats(e));
    if (e.containsKey('senderIntervalMs')) {
      _senderIntervalExpiry?.cancel();
      if (RemoteStats.boundedInterval(e['senderIntervalMs']) != null) {
        _senderIntervalExpiry = Timer(const Duration(seconds: 3), () {
          update((s) => s.copyWith(clearSenderInterval: true));
        });
      }
    }
    _hostStatsExpiry?.cancel();
    _hostStatsExpiry = Timer(const Duration(seconds: 3), () {
      update((s) => s.copyWith(clearHostFrameStats: true));
    });
  }

  void applyLocalFrameStats(
    Map<String, Object?> e, {
    required bool displaysBusy,
  }) {
    if (displaysBusy) {
      _localStatsExpiry?.cancel();
      update((s) => s.copyWith(clearLocalFrameStats: true));
      return;
    }
    update((s) => s.applyLocalFrameStats(e));
    if (e.containsKey('receiveIntervalMs')) {
      _receiveIntervalExpiry?.cancel();
      if (RemoteStats.boundedInterval(e['receiveIntervalMs']) != null) {
        _receiveIntervalExpiry = Timer(const Duration(seconds: 3), () {
          update((s) => s.copyWith(clearReceiveInterval: true));
        });
      }
    }
    _localStatsExpiry?.cancel();
    _localStatsExpiry = Timer(const Duration(seconds: 3), () {
      update((s) => s.copyWith(clearLocalFrameStats: true));
    });
  }

  void clearLocalStats() {
    _localStatsExpiry?.cancel();
    update((s) => s.copyWith(clearLocalFrameStats: true));
  }

  void cancelFrameStats() {
    _hostStatsExpiry?.cancel();
    _localStatsExpiry?.cancel();
  }

  void cancelAll() {
    _hostStatsExpiry?.cancel();
    _localStatsExpiry?.cancel();
    _routeStatsExpiry?.cancel();
    _senderIntervalExpiry?.cancel();
    _receiveIntervalExpiry?.cancel();
  }
}
