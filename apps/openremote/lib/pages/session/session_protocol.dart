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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../../strings.dart';
import 'remote_models.dart';
import 'remote_stats_tracker.dart';
import 'session_displays.dart';
import 'stream_stall_monitor.dart';

/// Display commands that temporarily change the remote capture pipeline and
/// therefore invalidate live frame statistics until confirmed.
const displayMutationKinds = {
  'display-set',
  'display-add',
  'display-remove',
  'display-primary',
  'display-config',
};

/// Viewer events after which saved display scale and virtual display mode can
/// be re-applied once the session is idle and controllable.
const displayRestoreTriggerKinds = {
  'accepted',
  'video-size',
  'display-list',
  'display-confirmed',
  'display-error',
  'quality-ready',
  'quality-applied',
  'quality-error',
  'video-applied',
  'video-error',
};

/// Monotonic change-ID generator for host/viewer request-response correlation.
class SessionChangeIds {
  SessionChangeIds(this.prefix);

  final String prefix;
  int _seq = 0;

  String next() => '$prefix${DateTime.now().millisecondsSinceEpoch}-${_seq++}';
}

/// Whether [preference] selects a color-stream mode (`normal`, `h265-444`,
/// `h265-hdr`) rather than a codec preference.
bool isColorPreference(String preference) =>
    const {'normal', 'h265-444', 'h265-hdr'}.contains(preference);

/// Shared `CtlScreen.setDisplayTiming` validation and dispatch for desktop and
/// mobile sessions. Returns `null` when the request was sent, or an error text.
String? configureSessionDisplayTiming(
  SessionDisplays? displays,
  int width,
  int height,
  int refreshMilliHz,
) {
  final display = displays?.active;
  if (displays == null || display == null) return '没有当前显示器';
  if (!display.canResize) return '当前显示器不能改分辨率';
  if (displays.busy) return '上一个显示器设置还在进行';
  displays.configureMode(
    display,
    VirtualDisplayMode(Size(width.toDouble(), height.toDouble()), refreshMilliHz),
  );
  return null;
}

/// Applies a capture format event onto [stats].
RemoteStats applyQualityOrVideoEvent(
  RemoteStats stats,
  Map<String, Object?> e, {
  bool updateNative = false,
}) {
  final ready = e['kind'] == 'quality-ready';
  final adapted = e['kind'] == 'video-adapted';
  final limit = sizeFromEvent(e, 'limitWidth', 'limitHeight');
  final size = sizeFromEvent(e, 'width', 'height');
  final encoder = e['encoder'] as String?;
  final capture = e['capture'] as String?;
  return stats.copyWith(
    clearLocalFrameStats: !ready,
    formatReady: ready ? e['videoFormat'] == true : null,
    extendedSizes: ready ? e['extendedSizes'] == true : null,
    maxBitrate: ready
        ? (e['maxBitrate'] as num?)?.toInt() ?? defaultSessionBitrate
        : null,
    limit: limit,
    size: size,
    // At "original" the picture is the remote screen itself.
    native: updateNative && limit == RemoteStats.original ? size : null,
    targetFps: (e['fps'] as num?)?.toInt(),
    pending: adapted ? null : false,
    modes: RemoteDisplayMode.listFrom(e['modes']),
    mode: e['mode'] as String?,
    encoder: encoder != null && encoder.isNotEmpty ? encoder : null,
    capture: capture != null && capture.isNotEmpty ? capture : null,
  );
}

/// Applies a `'mode-applied'` event onto [stats].
RemoteStats applyModeAppliedEvent(
  RemoteStats stats,
  Map<String, Object?> e, {
  bool updateSize = false,
}) {
  final size = updateSize ? sizeFromEvent(e, 'width', 'height') : null;
  final encoder = e['encoder'] as String?;
  final capture = e['capture'] as String?;
  return stats.copyWith(
    size: size,
    native: updateSize && stats.limit == RemoteStats.original ? size : null,
    modes: RemoteDisplayMode.listFrom(e['modes']),
    mode: e['mode'] as String?,
    encoder: encoder != null && encoder.isNotEmpty ? encoder : null,
    capture: capture != null && capture.isNotEmpty ? capture : null,
    pending: false,
  );
}

/// Applies a `'capture-state'` event onto [stats].
RemoteStats applyCaptureStateEvent(RemoteStats stats, Map<String, Object?> e) {
  final encoder = e['encoder'] as String?;
  final capture = e['capture'] as String?;
  return stats.copyWith(
    encoder: encoder != null && encoder.isNotEmpty ? encoder : null,
    capture: capture != null && capture.isNotEmpty ? capture : null,
  );
}

/// Parses a `'video-size'` event and returns the new video [Size] together
/// with the updated [RemoteStats].
(Size, RemoteStats) applyVideoSizeEvent(
  RemoteStats stats,
  Map<String, Object?> e,
) {
  final size = Size(
    (e['width'] as num).toDouble(),
    (e['height'] as num).toDouble(),
  );
  return (
    size,
    stats.copyWith(since: stats.since ?? DateTime.now(), size: size),
  );
}

/// Clears transient frame/RTT stats when the stream enters `'recovering'`.
RemoteStats resetStatsForRecovery(
  RemoteStatsTracker tracker,
  RemoteStats stats,
) {
  tracker.cancelAll();
  return stats.copyWith(
    clearHostFrameStats: true,
    clearLocalFrameStats: true,
    clearRtt: true,
  );
}

/// Restores saved display scale and mode when [e] finishes a control/video
/// step and the session is idle and controllable.
void restoreDisplaysIfReady(
  SessionDisplays? displays,
  Map<String, Object?> e, {
  required bool ready,
}) {
  if (displays != null &&
      ready &&
      displayRestoreTriggerKinds.contains(e['kind'])) {
    displays.restoreScale();
    displays.restoreMode();
  }
}

/// Sends a display-mode change when guards pass. Returns `true` if sent.
bool requestSessionDisplayMode({
  required ORRemoteViewer? viewer,
  required RemoteStats? stats,
  required SessionDisplays? displays,
  required StreamStallMonitor? streamStalls,
  required SessionChangeIds changeIds,
  required String mode,
  bool busyExtra = false,
  bool skipIfSame = false,
}) {
  if (viewer == null ||
      stats == null ||
      stats.pending ||
      stats.codecPending ||
      displays?.busy == true ||
      stats.usesColorStream ||
      busyExtra ||
      (skipIfSame && stats.mode == mode)) {
    return false;
  }
  streamStalls?.settingsChanged();
  viewer.setDisplayMode(changeIds.next(), mode);
  return true;
}

/// Sends a video-format change when guards pass. Returns `true` if sent.
bool requestSessionVideoFormat({
  required ORRemoteViewer? viewer,
  required RemoteStats? stats,
  required SessionDisplays? displays,
  required StreamStallMonitor? streamStalls,
  required SessionChangeIds changeIds,
  required Size limit,
  required int fps,
  bool checkCodecAndDisplays = true,
  bool fixedSize = false,
}) {
  if (viewer == null ||
      stats == null ||
      !stats.formatReady ||
      stats.pending ||
      (checkCodecAndDisplays &&
          (stats.codecPending || displays?.busy == true))) {
    return false;
  }
  streamStalls?.settingsChanged();
  viewer.setVideoFormat(
    changeIds.next(),
    limit.width.toInt(),
    limit.height.toInt(),
    fps,
    fixedSize: fixedSize,
  );
  return true;
}

void showAdaptationNotice(BuildContext context, Map<String, Object?> event, {VoidCallback? onInserted}) {
  if (event['adaptationNotice'] != true || !context.mounted) return;
  final overlay = Overlay.maybeOf(context);
  final height = event['height'];
  final fps = event['fps'];
  if (overlay == null || height is! int || fps is! int) return;
  final text = S.of(context).reducedVideo(height, fps);
  final entry = OverlayEntry(
    builder: (ctx) => IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(ORSpace.md),
            child: ORGlass.popover(
              padding: const EdgeInsets.symmetric(horizontal: ORSpace.md, vertical: ORSpace.sm),
              child: DefaultTextStyle(
                style: ctx.or.text.body.copyWith(
                  color: ctx.or.colors.textPrimary,
                  decoration: TextDecoration.none,
                ),
                child: Text(text),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  onInserted?.call();
  Future<void>.delayed(const Duration(seconds: 3), () {
    entry.remove();
    entry.dispose();
  });
}
