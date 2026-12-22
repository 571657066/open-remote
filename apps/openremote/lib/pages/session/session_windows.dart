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
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../../strings.dart';
import 'remote_models.dart';

class RemoteWindowItem {
  const RemoteWindowItem({
    required this.windowId,
    required this.pid,
    required this.appName,
    required this.title,
    required this.width,
    required this.height,
    required this.scale,
    required this.minimized,
    required this.iconKey,
  });

  final int windowId;
  final int pid;
  final String appName;
  final String title;
  final int width;
  final int height;
  final double scale;
  final bool minimized;
  final String iconKey;

  static RemoteWindowItem? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final wid = (raw['windowId'] as num?)?.toInt() ?? 0;
    if (wid == 0) return null;
    final app = (raw['appName'] as String?)?.trim() ?? '';
    final title = (raw['title'] as String?)?.trim() ?? '';
    return RemoteWindowItem(
      windowId: wid,
      pid: (raw['pid'] as num?)?.toInt() ?? 0,
      appName: app.isNotEmpty ? app : (title.isNotEmpty ? title : 'Window'),
      title: title,
      width: (raw['width'] as num?)?.round() ?? 0,
      height: (raw['height'] as num?)?.round() ?? 0,
      scale: (raw['scale'] as num?)?.toDouble() ?? 1.0,
      minimized: raw['minimized'] == true,
      iconKey: raw['iconKey'] as String? ?? '',
    );
  }

  Map<String, Object?> toJson() => {
    'windowId': windowId,
    'pid': pid,
    'appName': appName,
    'title': title,
    'width': width,
    'height': height,
    'scale': scale,
    'minimized': minimized,
    'iconKey': iconKey,
  };
}

class RemoteWindowStream {
  const RemoteWindowStream({
    required this.slot,
    required this.epoch,
    required this.windowId,
    required this.pid,
    required this.appName,
    required this.title,
    required this.width,
    required this.height,
    this.canvasWidth = 0,
    this.canvasHeight = 0,
    this.contentX = 0,
    this.contentY = 0,
    required this.scale,
    required this.minimized,
    required this.state,
    this.codec = '',
    required this.encoder,
    required this.capture,
  });

  final int slot;
  final int epoch;
  final int windowId;
  final int pid;
  final String appName;
  final String title;
  final int width;
  final int height;
  final int canvasWidth;
  final int canvasHeight;
  final int contentX;
  final int contentY;
  final double scale;
  final bool minimized;
  final String state;
  final String codec;
  final String encoder;
  final String capture;

  bool get isSecureDesktop => state == 'secure-desktop' || state == 'locked';

  Size get effectiveCanvasSize {
    final w = canvasWidth > 0 ? canvasWidth : width;
    final h = canvasHeight > 0 ? canvasHeight : height;
    return Size(w > 0 ? w.toDouble() : 800, h > 0 ? h.toDouble() : 600);
  }

  static RemoteWindowStream? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final slot = (raw['slot'] as num?)?.toInt() ?? 0;
    final epoch = (raw['epoch'] as num?)?.toInt() ?? 0;
    final wid = (raw['windowId'] as num?)?.toInt() ?? 0;
    if (slot < 1 || slot > SessionWindows.maxWindowSlots || epoch <= 0 || wid == 0) {
      return null;
    }
    final w = (raw['width'] as num?)?.round() ?? 0;
    final h = (raw['height'] as num?)?.round() ?? 0;
    return RemoteWindowStream(
      slot: slot,
      epoch: epoch,
      windowId: wid,
      pid: (raw['pid'] as num?)?.toInt() ?? 0,
      appName: (raw['appName'] as String?) ?? '',
      title: (raw['title'] as String?) ?? '',
      width: w,
      height: h,
      canvasWidth: (raw['canvasWidth'] as num?)?.round() ?? w,
      canvasHeight: (raw['canvasHeight'] as num?)?.round() ?? h,
      contentX: (raw['contentX'] as num?)?.round() ?? 0,
      contentY: (raw['contentY'] as num?)?.round() ?? 0,
      scale: (raw['scale'] as num?)?.toDouble() ?? 1.0,
      minimized: raw['minimized'] == true,
      state: (raw['state'] as String?) ?? 'streaming',
      codec: (raw['codec'] as String?) ?? '',
      encoder: (raw['encoder'] as String?) ?? '',
      capture: (raw['capture'] as String?) ?? '',
    );
  }

  Map<String, Object?> toJson() => {
    'slot': slot,
    'epoch': epoch,
    'windowId': windowId,
    'pid': pid,
    'appName': appName,
    'title': title,
    'width': width,
    'height': height,
    if (canvasWidth > 0) 'canvasWidth': canvasWidth,
    if (canvasHeight > 0) 'canvasHeight': canvasHeight,
    if (contentX > 0) 'contentX': contentX,
    if (contentY > 0) 'contentY': contentY,
    'scale': scale,
    'minimized': minimized,
    'state': state,
    if (codec.isNotEmpty) 'codec': codec,
    'encoder': encoder,
    'capture': capture,
  };
}

class RemoteWindowStats {
  const RemoteWindowStats({
    required this.slot,
    this.windowId = 0,
    this.captureFps,
    this.encodeFps,
    this.sentFps,
    this.sentBps,
    this.captureMs,
    this.encodeMs,
    this.codec,
    this.encoder,
    this.capture,
    this.decodeMs,
    this.receiveFps,
    this.decodeFps,
    this.outputFps,
    this.frameLatencyMs,
    this.decoder,
    this.videoWidth,
    this.videoHeight,
  });

  final int slot;
  final int windowId;
  final double? captureFps;
  final double? encodeFps;
  final double? sentFps;
  final int? sentBps;
  final double? captureMs;
  final double? encodeMs;
  final String? codec;
  final String? encoder;
  final String? capture;
  final double? decodeMs;
  final double? receiveFps;
  final double? decodeFps;
  final double? outputFps;
  final double? frameLatencyMs;
  final String? decoder;
  final int? videoWidth;
  final int? videoHeight;

  Size? get videoSize =>
      videoWidth != null && videoHeight != null && videoWidth! > 0 && videoHeight! > 0
      ? Size(videoWidth!.toDouble(), videoHeight!.toDouble())
      : null;

  RemoteWindowStats copyWith({
    int? windowId,
    double? captureFps,
    double? encodeFps,
    double? sentFps,
    int? sentBps,
    double? captureMs,
    double? encodeMs,
    String? codec,
    String? encoder,
    String? capture,
    double? decodeMs,
    double? receiveFps,
    double? decodeFps,
    double? outputFps,
    double? frameLatencyMs,
    String? decoder,
    int? videoWidth,
    int? videoHeight,
  }) => RemoteWindowStats(
    slot: slot,
    windowId: windowId ?? this.windowId,
    captureFps: captureFps ?? this.captureFps,
    encodeFps: encodeFps ?? this.encodeFps,
    sentFps: sentFps ?? this.sentFps,
    sentBps: sentBps ?? this.sentBps,
    captureMs: captureMs ?? this.captureMs,
    encodeMs: encodeMs ?? this.encodeMs,
    codec: codec ?? this.codec,
    encoder: encoder ?? this.encoder,
    capture: capture ?? this.capture,
    decodeMs: decodeMs ?? this.decodeMs,
    receiveFps: receiveFps ?? this.receiveFps,
    decodeFps: decodeFps ?? this.decodeFps,
    outputFps: outputFps ?? this.outputFps,
    frameLatencyMs: frameLatencyMs ?? this.frameLatencyMs,
    decoder: decoder ?? this.decoder,
    videoWidth: videoWidth ?? this.videoWidth,
    videoHeight: videoHeight ?? this.videoHeight,
  );

  Map<String, Object?> toJson() => {
    'slot': slot,
    'windowId': windowId,
    if (captureFps != null) 'captureFps': captureFps,
    if (encodeFps != null) 'encodeFps': encodeFps,
    if (sentFps != null) 'sentFps': sentFps,
    if (sentBps != null) 'sentBps': sentBps,
    if (captureMs != null) 'captureMs': captureMs,
    if (encodeMs != null) 'encodeMs': encodeMs,
    if (codec != null && codec!.isNotEmpty) 'codec': codec,
    if (encoder != null && encoder!.isNotEmpty) 'encoder': encoder,
    if (capture != null && capture!.isNotEmpty) 'capture': capture,
    if (decodeMs != null) 'decodeMs': decodeMs,
    if (receiveFps != null) 'receiveFps': receiveFps,
    if (decodeFps != null) 'decodeFps': decodeFps,
    if (outputFps != null) 'outputFps': outputFps,
    if (frameLatencyMs != null) 'frameLatencyMs': frameLatencyMs,
    if (decoder != null && decoder!.isNotEmpty) 'decoder': decoder,
    if (videoWidth != null && videoWidth! > 0) 'videoWidth': videoWidth,
    if (videoHeight != null && videoHeight! > 0) 'videoHeight': videoHeight,
  };
}

/// Merges live single-window metrics onto the session's route/settings stats so
/// mobile HUD and network panels reflect the active window stream instead of
/// the paused main desktop stream.
RemoteStats mergeWindowHudStats(
  RemoteStats base,
  RemoteWindowStream win,
  RemoteWindowStats? stat,
) {
  final fps =
      stat?.outputFps ?? stat?.decodeFps ?? stat?.sentFps ?? stat?.encodeFps;
  final kbps = stat?.sentBps != null ? stat!.sentBps! / 1000.0 : base.kbps;
  final fallbackCanvas = win.effectiveCanvasSize;
  final scale = win.scale > 0 ? win.scale : 1.0;
  final size =
      stat?.videoSize ??
      Size(
        (fallbackCanvas.width * scale).roundToDouble(),
        (fallbackCanvas.height * scale).roundToDouble(),
      );
  final codec = stat?.codec != null && stat!.codec!.isNotEmpty
      ? stat.codec
      : (win.codec.isNotEmpty ? win.codec : base.codec);
  final encoder = stat?.encoder != null && stat!.encoder!.isNotEmpty
      ? stat.encoder
      : (win.encoder.isNotEmpty ? win.encoder : base.encoder);
  final capture = stat?.capture != null && stat!.capture!.isNotEmpty
      ? stat.capture
      : (win.capture.isNotEmpty ? win.capture : base.capture);
  final decoder = stat?.decoder != null && stat!.decoder!.isNotEmpty
      ? stat.decoder
      : base.decoder;
  return base.copyWith(
    fps: fps ?? 0,
    kbps: kbps,
    size: size,
    codec: codec,
    encoder: encoder,
    capture: capture,
    decoder: decoder,
    clearHostFrameStats: true,
    clearLocalFrameStats: true,
    captureMs: stat?.captureMs,
    encodeMs: stat?.encodeMs,
    decodeMs: stat?.decodeMs,
    frameLatencyMs: stat?.frameLatencyMs,
  );
}

typedef _RememberedWindow = ({
  int windowId,
  int pid,
  String appName,
  String title,
});

/// Manages remote per-window listing, open local windows (independent native
/// windows on desktop, single-window fullscreen texture on mobile), main-stream
/// pause/resume, reconnect auto-restore, and per-window hardware stats.
class SessionWindows extends ChangeNotifier {
  SessionWindows({this.desktop = false, this.autoPauseMain = true});

  static const int maxWindowSlots = 8;
  static const int _maxCachedIcons = 128;

  final bool desktop;
  final bool autoPauseMain;

  bool available = false;
  int maxSlots = maxWindowSlots;
  bool mainPaused = false;
  String negotiatedCodec = '';
  bool loading = false;
  String? lastError;
  List<RemoteWindowItem> windows = const [];
  final Map<String, Uint8List> icons = {};
  List<RemoteWindowStream> streams = const [];
  final Map<int, RemoteWindowStats> stats = {};
  final Map<int, int> textures = {};
  final Map<int, String> streamTokens = {};
  bool unifiedDetachedWindows = false;

  ORRemoteViewer? _viewer;
  int _seq = 0;
  Timer? _listTimeout;
  bool _userResumedMain = false;
  bool _pendingRestore = false;
  bool _waitingForMainFrame = false;

  // Restoring a window can immediately pause desktop video. Wait until
  // video-size has put the replacement desktop viewer into streaming.
  void mainFrameReady() {
    if (!_waitingForMainFrame) return;
    _waitingForMainFrame = false;
    if (available && _pendingRestore) requestList();
  }
  List<_RememberedWindow> _remembered = const [];
  bool _rememberedMainPaused = false;

  bool get hasOpenWindows => streams.isNotEmpty;

  /// On mobile, the single active window stream shown fullscreen.
  RemoteWindowStream? get activeMobileStream =>
      desktop ? null : streams.firstOrNull;

  /// On mobile, the Flutter texture id for [activeMobileStream].
  int? get activeMobileTextureId {
    final active = activeMobileStream;
    return active == null ? null : textures[active.slot];
  }

  RemoteWindowStream? streamForWindow(int windowId) {
    for (final s in streams) {
      if (s.windowId == windowId) return s;
    }
    return null;
  }

  RemoteWindowStream? streamForSlot(int slot) {
    for (final s in streams) {
      if (s.slot == slot) return s;
    }
    return null;
  }

  void clearRemembered() {
    _remembered = const [];
    _rememberedMainPaused = false;
    _pendingRestore = false;
  }

  void bind(ORRemoteViewer? viewer, {bool waitForMainFrame = false}) {
    _waitingForMainFrame = viewer != null && waitForMainFrame;
    if (viewer == null && streams.isNotEmpty) {
      _remembered = [
        for (final s in streams)
          (windowId: s.windowId, pid: s.pid, appName: s.appName, title: s.title),
      ];
      _rememberedMainPaused = mainPaused;
    }
    _viewer = viewer;
    unifiedDetachedWindows = viewer?.unifiedDetachedWindows == true;
    _listTimeout?.cancel();
    _listTimeout = null;
    available = false;
    maxSlots = maxWindowSlots;
    mainPaused = false;
    negotiatedCodec = '';
    loading = false;
    lastError = null;
    windows = const [];
    // Preserve decoded app icons across transient reconnects so the host does
    // not need to retransmit PNG bitmaps on every refresh; callers can clear
    // via clearIcons() when switching devices.
    streams = const [];
    stats.clear();
    textures.clear();
    streamTokens.clear();
    _userResumedMain = false;
    _pendingRestore = viewer != null && _remembered.isNotEmpty;
    notifyListeners();
  }

  void clearIcons() {
    if (icons.isEmpty) return;
    icons.clear();
    notifyListeners();
  }

  String? requestList() {
    final viewer = _viewer;
    if (viewer == null) return null;
    final id = 'w${++_seq}';
    loading = true;
    lastError = null;
    _listTimeout?.cancel();
    _listTimeout = Timer(const Duration(seconds: 6), () {
      if (loading) {
        loading = false;
        notifyListeners();
      }
    });
    final known = icons.keys.take(_maxCachedIcons).toList(growable: false);
    viewer.windowCommand({
      'kind': 'window-list-request',
      'id': id,
      if (known.isNotEmpty) 'knownIcons': known,
    });
    notifyListeners();
    return id;
  }

  void openWindow(int windowId) {
    final viewer = _viewer;
    if (viewer == null || !available || windowId == 0) return;
    lastError = null;
    _userResumedMain = false;
    if (!desktop) {
      // Mobile views one window fullscreen at a time; close any prior window first.
      for (final st in List<RemoteWindowStream>.from(streams)) {
        if (st.windowId != windowId) {
          viewer.windowCommand({'kind': 'window-close', 'slot': st.slot, 'epoch': st.epoch});
        }
      }
    }
    viewer.windowCommand({'kind': 'window-open', 'windowId': windowId});
    notifyListeners();
  }

  void closeWindow(int slot, int epoch) {
    final viewer = _viewer;
    if (viewer == null || slot < 1 || slot > maxWindowSlots) return;
    viewer.windowCommand({'kind': 'window-close', 'slot': slot, 'epoch': epoch});
  }

  void closeAllWindows() {
    final viewer = _viewer;
    if (viewer == null) return;
    for (final st in List<RemoteWindowStream>.from(streams)) {
      viewer.windowCommand({'kind': 'window-close', 'slot': st.slot, 'epoch': st.epoch});
    }
    clearRemembered();
  }

  void setMainPaused(bool paused) {
    final viewer = _viewer;
    if (viewer == null || !available) return;
    _userResumedMain = !paused;
    viewer.windowCommand({'kind': 'window-main-pause', 'paused': paused});
  }

  void returnToFullscreen() {
    final viewer = _viewer;
    if (viewer == null) return;
    if (desktop) {
      setMainPaused(false);
      viewer.windowCommand({'kind': 'window-focus-main'});
    } else {
      closeAllWindows();
      if (mainPaused) setMainPaused(false);
    }
  }

  void resizeWindow(int slot, int epoch, int width, int height) {
    final viewer = _viewer;
    if (viewer == null || slot < 1 || slot > maxWindowSlots) return;
    viewer.windowCommand({
      'kind': 'window-resize',
      'slot': slot,
      'epoch': epoch,
      'width': width,
      'height': height,
    });
  }

  void resizeLocalWindow(int slot, int width, int height) {
    final viewer = _viewer;
    if (viewer == null || slot < 1 || slot > maxWindowSlots) return;
    viewer.windowCommand({
      'kind': 'window-resize-local',
      'slot': slot,
      'width': width,
      'height': height,
    });
  }

  void focusWindow(int slot, int epoch) {
    final viewer = _viewer;
    if (viewer == null || slot < 1 || slot > maxWindowSlots) return;
    viewer.windowCommand({'kind': 'window-focus', 'slot': slot, 'epoch': epoch});
  }

  void _restoreRememberedWindows() {
    final toRestore = _remembered;
    final wantPause = _rememberedMainPaused;
    _pendingRestore = false;
    _remembered = const [];
    _rememberedMainPaused = false;
    if (toRestore.isEmpty || !available) return;
    final used = <int>{for (final s in streams) s.windowId};
    final limit = desktop ? maxSlots : 1;
    var opened = 0;
    for (final prev in toRestore) {
      if (opened >= limit) break;
      RemoteWindowItem? match;
      for (final w in windows) {
        if (!used.contains(w.windowId) && w.windowId == prev.windowId) {
          match = w;
          break;
        }
      }
      match ??= windows.where((w) =>
          !used.contains(w.windowId) &&
          prev.pid > 0 &&
          w.pid == prev.pid &&
          w.appName == prev.appName).firstOrNull;
      match ??= windows.where((w) =>
          !used.contains(w.windowId) &&
          w.appName == prev.appName &&
          (prev.title.isEmpty || w.title == prev.title)).firstOrNull;
      if (match != null) {
        used.add(match.windowId);
        openWindow(match.windowId);
        opened++;
      }
    }
    if (opened > 0 && wantPause) {
      _userResumedMain = false;
    }
  }

  bool receive(Map<String, Object?> event) {
    final kind = event['kind'];
    if (kind is! String || !kind.startsWith('window-')) return false;
    switch (kind) {
      case 'window-state':
        final wasAvailable = available;
        final prevCount = streams.length;
        available = event['available'] == true;
        final maxRaw = (event['maxSlots'] as num?)?.toInt();
        if (maxRaw != null && maxRaw > 0) maxSlots = maxRaw;
        mainPaused = event['mainPaused'] == true;
        final codecRaw = event['codec'];
        if (codecRaw is String && codecRaw.isNotEmpty) {
          negotiatedCodec = codecRaw;
        }
        final rawStreams = event['streams'];
        final nextStreams = <RemoteWindowStream>[];
        if (rawStreams is List) {
          for (final item in rawStreams) {
            final parsed = RemoteWindowStream.fromMap(item);
            if (parsed != null) nextStreams.add(parsed);
          }
        }
        streams = List.unmodifiable(nextStreams);
        final rawTextures = event['textures'];
        if (rawTextures is Map) {
          textures.clear();
          for (final entry in rawTextures.entries) {
            final slot = int.tryParse('${entry.key}');
            final texId = (entry.value as num?)?.toInt();
            if (slot != null && slot >= 1 && slot <= maxWindowSlots && texId != null) {
              textures[slot] = texId;
            }
          }
        }
        final rawTokens = event['streamTokens'];
        if (rawTokens is Map) {
          streamTokens.clear();
          for (final entry in rawTokens.entries) {
            final slot = int.tryParse('${entry.key}');
            final tok = entry.value;
            if (slot != null &&
                slot >= 1 &&
                slot <= maxWindowSlots &&
                tok is String &&
                tok.isNotEmpty) {
              streamTokens[slot] = tok;
            }
          }
        }
        final activeSlots = {for (final s in streams) s.slot};
        stats.removeWhere((slot, _) => !activeSlots.contains(slot));
        textures.removeWhere((slot, _) => !activeSlots.contains(slot));
        streamTokens.removeWhere((slot, _) => !activeSlots.contains(slot));
        if (streams.isNotEmpty) {
          _remembered = [
            for (final s in streams)
              (windowId: s.windowId, pid: s.pid, appName: s.appName, title: s.title),
          ];
          _rememberedMainPaused = mainPaused;
          // Auto-pause the main fullscreen desktop video stream so bandwidth and
          // encoder capacity go to active windows (unless user explicitly resumed main).
          if (autoPauseMain && !mainPaused && !_userResumedMain && (prevCount == 0 || !desktop)) {
            _viewer?.windowCommand({'kind': 'window-main-pause', 'paused': true});
          }
        } else {
          _userResumedMain = false;
          if (available && prevCount > 0 && !_pendingRestore) {
            // Channel teardown also emits an empty list. Preserve windows then.
            _remembered = const [];
            _rememberedMainPaused = false;
          }
        }
        if (available && !wasAvailable && _pendingRestore && !_waitingForMainFrame) {
          requestList();
        }
        notifyListeners();
        return true;
      case 'window-list':
        _listTimeout?.cancel();
        _listTimeout = null;
        loading = false;
        final rawList = event['windows'];
        final parsed = <RemoteWindowItem>[];
        if (rawList is List) {
          for (final item in rawList) {
            final w = RemoteWindowItem.fromMap(item);
            if (w != null) parsed.add(w);
          }
        }
        windows = List.unmodifiable(parsed);
        if (_pendingRestore && available && !_waitingForMainFrame) {
          _restoreRememberedWindows();
        }
        notifyListeners();
        return true;
      case 'window-icons':
        final rawIcons = event['icons'];
        if (rawIcons is Map) {
          var changed = false;
          for (final entry in rawIcons.entries) {
            final k = entry.key;
            final v = entry.value;
            if (k is String && v is String && v.isNotEmpty) {
              try {
                final decoded = base64Decode(v);
                // Refresh LRU order in Dart's LinkedHashMap.
                icons.remove(k);
                icons[k] = decoded;
                while (icons.length > _maxCachedIcons) {
                  icons.remove(icons.keys.first);
                }
                changed = true;
              } catch (_) {}
            }
          }
          if (changed) notifyListeners();
        }
        return true;
      case 'window-stats':
        final samples = event['stats'];
        if (samples is List) {
          for (final item in samples) {
            if (item is! Map) continue;
            final slot = (item['slot'] as num?)?.toInt() ?? 0;
            if (slot < 1 || slot > maxWindowSlots) continue;
            final prev = stats[slot] ?? RemoteWindowStats(slot: slot);
            stats[slot] = prev.copyWith(
              windowId: (item['windowId'] as num?)?.toInt(),
              captureFps: (item['captureFps'] as num?)?.toDouble(),
              encodeFps: (item['encodeFps'] as num?)?.toDouble(),
              sentFps: ((item['sentFps'] ?? item['fps']) as num?)?.toDouble(),
              sentBps: (item['sentBps'] as num?)?.toInt(),
              captureMs: (item['captureMs'] as num?)?.toDouble(),
              encodeMs: (item['encodeMs'] as num?)?.toDouble(),
              codec: item['codec'] as String?,
              encoder: item['encoder'] as String?,
              capture: item['capture'] as String?,
            );
          }
          notifyListeners();
        }
        return true;
      case 'window-local-stats':
        final slot = (event['slot'] as num?)?.toInt() ?? 0;
        if (slot >= 1 && slot <= maxWindowSlots) {
          final prev = stats[slot] ?? RemoteWindowStats(slot: slot);
          stats[slot] = prev.copyWith(
            windowId: (event['windowId'] as num?)?.toInt(),
            decodeMs: (event['decodeMs'] as num?)?.toDouble(),
            receiveFps: (event['receiveFps'] as num?)?.toDouble(),
            decodeFps: (event['decodeFps'] as num?)?.toDouble(),
            outputFps: (event['outputFps'] as num?)?.toDouble(),
            frameLatencyMs: (event['frameLatencyMs'] as num?)?.toDouble(),
            decoder: event['decoder'] as String?,
            videoWidth: (event['videoWidth'] as num?)?.toInt(),
            videoHeight: (event['videoHeight'] as num?)?.toInt(),
          );
          notifyListeners();
        }
        return true;
      case 'window-return-fullscreen':
        returnToFullscreen();
        return true;
      case 'window-closed':
        return true;
      case 'window-error':
        _listTimeout?.cancel();
        _listTimeout = null;
        loading = false;
        lastError = event['error'] as String?;
        notifyListeners();
        return true;
    }
    return false;
  }

  @override
  void dispose() {
    _listTimeout?.cancel();
    super.dispose();
  }
}

/// Modal picker letting the user select one or more remote application windows
/// to open as independent native local windows.
Future<void> showRemoteWindowPickerDialog(
  BuildContext context,
  SessionWindows remoteWindows,
) {
  remoteWindows.requestList();
  return showOUDialog<void>(
    context,
    builder: (context) => ListenableBuilder(
      listenable: remoteWindows,
      builder: (context, _) {
        final s = S.of(context);
        final c = context.or.colors;
        final t = context.or.text;
        return ORDialog(
          title: s.remoteWindowList,
          width: 540,
          closeTooltip: s.close,
          actions: [
            if (remoteWindows.mainPaused)
              ORButton(
                label: s.returnToFullscreenAction,
                variant: ORButtonVariant.secondary,
                onPressed: () {
                  remoteWindows.returnToFullscreen();
                  Navigator.pop(context);
                },
              ),
            ORButton(
              label: s.refreshWindows,
              variant: ORButtonVariant.secondary,
              onPressed: remoteWindows.loading ? null : remoteWindows.requestList,
            ),
            ORButton(
              label: s.close,
              onPressed: () => Navigator.pop(context),
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.openWindowsCount(remoteWindows.streams.length, remoteWindows.maxSlots),
                      style: t.label.copyWith(color: c.textSecondary),
                    ),
                  ),
                  if (remoteWindows.negotiatedCodec.isNotEmpty) ...[
                    Text(
                      remoteWindows.negotiatedCodec.toUpperCase(),
                      style: t.mono.copyWith(color: c.textTertiary, fontSize: 11),
                    ),
                    const SizedBox(width: ORSpace.sm),
                  ],
                  if (remoteWindows.loading)
                    const SizedBox.square(
                      dimension: 14,
                      child: ORLoading(strokeWidth: 1.5),
                    ),
                ],
              ),
              const SizedBox(height: ORSpace.sm),
              if (!remoteWindows.available)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: ORSpace.lg),
                  child: Text(
                    s.windowRemoteUnsupported,
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: c.textSecondary),
                  ),
                )
              else if (remoteWindows.loading && remoteWindows.windows.isEmpty)
                const SizedBox(
                  height: 160,
                  child: Center(child: ORLoading()),
                )
              else if (remoteWindows.windows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: ORSpace.lg),
                  child: Text(
                    s.noRemoteWindows,
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: c.textSecondary),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: remoteWindows.windows.length,
                    separatorBuilder: (_, _) => Divider(height: 1, color: c.divider),
                    itemBuilder: (context, index) {
                      final w = remoteWindows.windows[index];
                      final openStream = remoteWindows.streamForWindow(w.windowId);
                      final openStats = openStream == null ? null : remoteWindows.stats[openStream.slot];
                      final iconBytes = remoteWindows.icons[w.iconKey];
                      final subtitle = w.title.isNotEmpty && w.title != w.appName
                          ? w.title
                          : '${w.width} × ${w.height}';
                      final codecHint = openStats?.decoder ?? openStream?.encoder ?? '';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: iconBytes != null
                                    ? Image.memory(
                                        iconBytes,
                                        width: 28,
                                        height: 28,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, _, _) => Icon(
                                          AppIcons.window,
                                          size: 20,
                                          color: c.textSecondary,
                                        ),
                                      )
                                    : Icon(
                                        AppIcons.window,
                                        size: 20,
                                        color: c.textSecondary,
                                      ),
                              ),
                            ),
                            const SizedBox(width: ORSpace.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          w.appName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: t.bodyStrong,
                                        ),
                                      ),
                                      if (w.minimized) ...[
                                        const SizedBox(width: 6),
                                        Text(
                                          s.windowMinimized,
                                          style: t.label.copyWith(color: c.warning),
                                        ),
                                      ],
                                    ],
                                  ),
                                  Text(
                                    codecHint.isNotEmpty ? '$subtitle · $codecHint' : subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.label.copyWith(color: c.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: ORSpace.sm),
                            Text(
                              '${w.width}×${w.height}',
                              style: t.mono.copyWith(color: c.textTertiary, fontSize: 11),
                            ),
                            const SizedBox(width: ORSpace.sm),
                            if (openStream != null)
                              ORButton(
                                label: s.windowCloseAction,
                                size: ORButtonSize.small,
                                variant: ORButtonVariant.secondary,
                                onPressed: () => remoteWindows.closeWindow(openStream.slot, openStream.epoch),
                              )
                            else
                              ORButton(
                                label: s.windowOpenAction,
                                size: ORButtonSize.small,
                                onPressed: remoteWindows.streams.length >= remoteWindows.maxSlots
                                    ? null
                                    : () {
                                        remoteWindows.openWindow(w.windowId);
                                        Navigator.pop(context);
                                      },
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
