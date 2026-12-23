// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/remote_models.dart';
import 'package:openremote_app/pages/session/session_windows.dart';

void main() {
  test('mergeWindowHudStats replaces paused main stats with active window stats', () {
    const pausedMain = RemoteStats(
      route: 'direct',
      protocol: 'udp',
      remoteType: 'host',
      address: '192.0.2.43',
      rtt: 4,
      loss: 0.0,
      fps: 0,
      kbps: 0,
      size: Size(1280, 580),
      codec: 'h265',
      bitrate: 30000000,
      limit: Size(1920, 1080),
      targetFps: 60,
      encoder: 'H.265 · VideoToolbox',
      capture: 'ScreenCaptureKit',
      decoder: 'H.265 · MediaCodec',
    );
    const activeWindow = RemoteWindowStream(
      slot: 1,
      epoch: 2,
      windowId: 1001,
      pid: 99,
      appName: 'Agent Sessions',
      title: 'Agent Sessions',
      width: 1200,
      height: 700,
      scale: 2.0,
      minimized: false,
      state: 'streaming',
      codec: 'h264',
      encoder: 'H.264 · VideoToolbox',
      capture: 'ScreenCaptureKit Window (GPU)',
    );
    const winStats = RemoteWindowStats(
      slot: 1,
      windowId: 1001,
      outputFps: 59.8,
      sentBps: 8400000,
      frameLatencyMs: 28.4,
      codec: 'h264',
      encoder: 'H.264 · VideoToolbox',
      capture: 'ScreenCaptureKit Window (GPU)',
      decoder: 'H.264 · MediaCodec (GPU)',
      videoWidth: 1920,
      videoHeight: 1120,
    );

    final merged = mergeWindowHudStats(pausedMain, activeWindow, winStats);

    // Keeps network route & user settings from session stats.
    expect(merged.route, 'direct');
    expect(merged.address, '192.0.2.43');
    expect(merged.rtt, 4);
    expect(merged.loss, 0.0);
    expect(merged.bitrate, 30000000);
    expect(merged.limit, const Size(1920, 1080));
    expect(merged.targetFps, 60);

    // Replaces paused main zeros/stale size with live active window metrics.
    expect(merged.fps, closeTo(59.8, 0.01));
    expect(merged.kbps, closeTo(8400.0, 0.1));
    expect(merged.size, const Size(1920, 1120));
    expect(merged.frameLatencyMs, closeTo(28.4, 0.01));
    expect(merged.codec, 'h264');
    expect(merged.encoder, 'H.264 · VideoToolbox');
    expect(merged.decoder, 'H.264 · MediaCodec (GPU)');
  });

  test('mergeWindowHudStats falls back to scaled logical window size before first local stats', () {
    const base = RemoteStats(fps: 0, kbps: 0, size: Size(1280, 580), codec: 'h265');
    const win = RemoteWindowStream(
      slot: 1,
      epoch: 1,
      windowId: 42,
      pid: 1,
      appName: 'Safari',
      title: 'Safari',
      width: 900,
      height: 600,
      scale: 2.0,
      minimized: false,
      state: 'streaming',
      codec: 'h265',
      encoder: 'H.265 · VideoToolbox',
      capture: 'ScreenCaptureKit Window (GPU)',
    );

    final merged = mergeWindowHudStats(base, win, null);
    expect(merged.size, const Size(1800, 1200));
    expect(merged.codec, 'h265');
  });
}
