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

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'remote_models.dart';
import 'session_ipc_protocol.dart';

/// Abstract view-client interface consumed by [SessionWindowShell].
/// Main window uses [LocalSessionClient]; child windows use [IpcSessionClient].
abstract class SessionViewClient {
  ValueListenable<SessionSharedState> get shared;
  ValueListenable<WindowViewportState> get viewport;

  /// Dispatches a user command to the session coordinator.
  Future<void> dispatch(SessionCommand command);

  /// Reports this viewport's geometry and visibility back to the coordinator.
  void reportViewportMetrics({
    required double width,
    required double height,
    required double scale,
    required bool fullScreen,
    required bool visible,
  });

  /// Notifies the coordinator that this viewport is detaching / closing.
  Future<void> detach({required String reason});

  void dispose();
}

/// Platform-agnostic bidirectional envelope transport between coordinator and child window.
abstract class SessionIpcTransport {
  Future<void> send(SessionIpcEnvelope envelope);
  Stream<SessionIpcEnvelope> get incoming;
  void dispose();
}

/// Deterministic in-memory paired transport for unit and widget tests.
class InMemoryIpcTransport implements SessionIpcTransport {
  InMemoryIpcTransport._();

  final _controller = StreamController<SessionIpcEnvelope>.broadcast();
  InMemoryIpcTransport? _peer;
  bool _disposed = false;
  final List<SessionIpcEnvelope> sentLog = [];

  static (InMemoryIpcTransport, InMemoryIpcTransport) pair() {
    final a = InMemoryIpcTransport._();
    final b = InMemoryIpcTransport._();
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  @override
  Stream<SessionIpcEnvelope> get incoming => _controller.stream;

  @override
  Future<void> send(SessionIpcEnvelope envelope) async {
    if (_disposed) return;
    sentLog.add(envelope);
    final peer = _peer;
    if (peer == null || peer._disposed) return;
    // Round-trip through JSON map to guarantee wire compatibility in tests.
    final decoded = SessionIpcEnvelope.fromJson(envelope.toJson());
    if (decoded != null && !peer._controller.isClosed) {
      peer._controller.add(decoded);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _peer = null;
    unawaited(_controller.close());
  }
}

/// macOS/Linux `desktop_multi_window` IPC transport built on `WindowController.invokeMethod`.
class MultiWindowIpcTransport implements SessionIpcTransport {
  MultiWindowIpcTransport({
    required this.peerWindowId,
    this.senderId,
    this.methodName = 'session.ipc',
    this.onPeerDisconnected,
  });

  final String peerWindowId;
  final String? senderId;
  final String methodName;
  final VoidCallback? onPeerDisconnected;
  final _controller = StreamController<SessionIpcEnvelope>.broadcast();
  bool _disposed = false;

  /// Extracts the originating viewport/window tag attached by [send].
  static String? senderOf(Object? arguments) {
    if (arguments is! Map) return null;
    final direct = arguments['_sender'];
    if (direct is String && direct.isNotEmpty) return direct;
    final payload = arguments['payload'];
    if (payload is Map) {
      final vp = payload['viewportId'];
      if (vp is String && vp.isNotEmpty) return vp;
    }
    return null;
  }

  @override
  Stream<SessionIpcEnvelope> get incoming => _controller.stream;

  /// Feeds an incoming `MethodCall` payload received by this engine's `WindowController`.
  bool handleIncoming(Object? arguments) {
    if (_disposed) return false;
    final envelope = SessionIpcEnvelope.fromJson(arguments);
    if (envelope == null) return false;
    if (!_controller.isClosed) _controller.add(envelope);
    return true;
  }

  @override
  Future<void> send(SessionIpcEnvelope envelope) async {
    if (_disposed) return;
    try {
      final wire = senderId == null
          ? envelope.toJson()
          : <String, Object?>{...envelope.toJson(), '_sender': senderId};
      await WindowController.fromWindowId(
        peerWindowId,
      ).invokeMethod<void>(methodName, wire);
    } on MissingPluginException {
      onPeerDisconnected?.call();
    } on PlatformException {
      onPeerDisconnected?.call();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_controller.close());
  }
}

class _AttachedViewport {
  _AttachedViewport({
    required this.viewportId,
    required this.transport,
    required this.subscription,
  });

  final String viewportId;
  final SessionIpcTransport transport;
  final StreamSubscription<SessionIpcEnvelope> subscription;
  String? sentIconKey;
  SessionSharedState? lastShared;
}

typedef ViewportMetricsHandler = void Function(
  String viewportId, {
  required double width,
  required double height,
  required double scale,
  required bool fullScreen,
  required bool visible,
});

/// Main-window IPC hub: pushes versioned state snapshots, delta shared updates,
/// per-viewport updates (with icon caching), and 1 Hz per-stream stats to all
/// attached child windows, and routes child commands to the coordinator.
class SessionIpcHub {
  SessionIpcHub({
    required this.sessionId,
    required this.readShared,
    required this.readViewport,
    required this.onCommand,
    this.onViewportAttached,
    this.onViewportMetrics,
    this.onViewportDetached,
  });

  final String sessionId;
  final SessionSharedState Function() readShared;
  final WindowViewportState? Function(String viewportId) readViewport;
  final Future<void> Function(SessionCommand command) onCommand;
  final void Function(String viewportId, ViewportKind kind, int slot, int epoch)?
  onViewportAttached;
  final ViewportMetricsHandler? onViewportMetrics;
  final void Function(String viewportId, String reason)? onViewportDetached;

  final _attached = <String, _AttachedViewport>{};
  int _seq = 0;
  bool _closed = false;

  int get attachedCount => _attached.length;
  Iterable<String> get attachedViewportIds => _attached.keys;

  int _nextSeq() => ++_seq;

  /// Registers a child window transport for [viewportId].
  void registerViewport(String viewportId, SessionIpcTransport transport) {
    if (_closed) return;
    unregisterViewport(viewportId);
    late final _AttachedViewport entry;
    final sub = transport.incoming.listen((envelope) {
      if (_closed || envelope.sessionId != sessionId) return;
      unawaited(_handleMessage(entry, envelope));
    });
    entry = _AttachedViewport(
      viewportId: viewportId,
      transport: transport,
      subscription: sub,
    );
    _attached[viewportId] = entry;
  }

  void unregisterViewport(String viewportId) {
    final existing = _attached.remove(viewportId);
    if (existing == null) return;
    unawaited(existing.subscription.cancel());
    existing.transport.dispose();
  }

  Future<void> _handleMessage(
    _AttachedViewport entry,
    SessionIpcEnvelope envelope,
  ) async {
    switch (envelope.type) {
      case 'viewport.attach':
        final kind = ViewportKind.fromWire(envelope.payload['kind']);
        final slot = (envelope.payload['slot'] as num?)?.toInt() ?? 0;
        final epoch = (envelope.payload['epoch'] as num?)?.toInt() ?? 0;
        onViewportAttached?.call(entry.viewportId, kind, slot, epoch);
        final shared = readShared();
        final vp =
            readViewport(entry.viewportId) ??
            WindowViewportState(
              viewportId: entry.viewportId,
              kind: kind,
              slot: slot,
              epoch: epoch,
            );
        entry.lastShared = shared;
        entry.sentIconKey = vp.iconKey.isNotEmpty && vp.iconBytes != null
            ? vp.iconKey
            : null;
        await entry.transport.send(
          SessionIpcEnvelope(
            sessionId: sessionId,
            seq: _nextSeq(),
            type: 'state.snapshot',
            requestId: envelope.requestId,
            payload: {
              'shared': shared.toJson(),
              'viewport': vp.toJson(includeIconBytes: true),
            },
          ),
        );
      case 'viewport.metrics':
        onViewportMetrics?.call(
          entry.viewportId,
          width: (envelope.payload['width'] as num?)?.toDouble() ?? 0,
          height: (envelope.payload['height'] as num?)?.toDouble() ?? 0,
          scale: (envelope.payload['scale'] as num?)?.toDouble() ?? 1,
          fullScreen: envelope.payload['fullScreen'] == true,
          visible: envelope.payload['visible'] != false,
        );
      case 'viewport.detach':
        final reason = envelope.payload['reason'] as String? ?? 'user_close';
        unregisterViewport(entry.viewportId);
        onViewportDetached?.call(entry.viewportId, reason);
      case 'cmd':
        final cmd = SessionCommand.fromJson(envelope.payload);
        if (cmd == null) {
          await _replyCommand(entry, envelope.requestId, ok: false, error: 'invalid_command');
          return;
        }
        try {
          await onCommand(cmd);
          await _replyCommand(entry, envelope.requestId, ok: true);
        } catch (err) {
          await _replyCommand(entry, envelope.requestId, ok: false, error: '$err');
        }
    }
  }

  Future<void> _replyCommand(
    _AttachedViewport entry,
    String? requestId, {
    required bool ok,
    String? error,
  }) async {
    if (_closed || requestId == null || !_attached.containsKey(entry.viewportId)) {
      return;
    }
    await entry.transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'cmd.reply',
        requestId: requestId,
        payload: {'ok': ok, 'error': ?error},
      ),
    );
  }

  /// Pushes [next] shared state to all attached child viewports whose last sent
  /// shared state differs (zero polling).
  Future<void> broadcastShared(SessionSharedState next) async {
    if (_closed || _attached.isEmpty) return;
    final targets = _attached.values.toList();
    for (final entry in targets) {
      if (entry.lastShared == next) continue;
      entry.lastShared = next;
      await entry.transport.send(
        SessionIpcEnvelope(
          sessionId: sessionId,
          seq: _nextSeq(),
          type: 'state.shared',
          payload: next.toJson(),
        ),
      );
    }
  }

  /// Pushes updated viewport metadata to [viewportId], caching PNG icon bytes by `iconKey`.
  Future<void> pushViewport(String viewportId, WindowViewportState next) async {
    if (_closed) return;
    final entry = _attached[viewportId];
    if (entry == null) return;
    final includeIcon =
        next.iconKey.isNotEmpty &&
        next.iconBytes != null &&
        next.iconKey != entry.sentIconKey;
    if (includeIcon) entry.sentIconKey = next.iconKey;
    await entry.transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'state.viewport',
        payload: next.toJson(includeIconBytes: includeIcon),
      ),
    );
  }

  /// Pushes 1 Hz per-window stream stats + shared link stats to [viewportId].
  Future<void> pushStats(
    String viewportId,
    WindowStreamStats streamStats,
    RemoteStats sharedStats,
  ) async {
    if (_closed) return;
    final entry = _attached[viewportId];
    if (entry == null) return;
    await entry.transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'state.stats',
        payload: {
          'viewportId': viewportId,
          'streamStats': streamStats.toJson(),
          'sharedStats': remoteStatsToJson(sharedStats),
        },
      ),
    );
  }

  /// Broadcasts `session.closed` to all child viewports and releases resources.
  Future<void> closeSession({String reason = 'main_closed'}) async {
    if (_closed) return;
    _closed = true;
    final entries = _attached.values.toList();
    _attached.clear();
    for (final entry in entries) {
      try {
        await entry.transport.send(
          SessionIpcEnvelope(
            sessionId: sessionId,
            seq: _nextSeq(),
            type: 'session.closed',
            payload: {'reason': reason},
          ),
        );
      } catch (_) {}
      unawaited(entry.subscription.cancel());
      entry.transport.dispose();
    }
  }
}

/// Child-window [SessionViewClient] backed by [SessionIpcTransport].
class IpcSessionClient implements SessionViewClient {
  IpcSessionClient({
    required this.sessionId,
    required this.viewportId,
    required this.kind,
    required this.slot,
    required this.epoch,
    required this.transport,
    this.onSessionClosed,
    this.commandTimeout = const Duration(seconds: 5),
    SessionSharedState? initialShared,
    WindowViewportState? initialViewport,
  }) : _shared = ValueNotifier(initialShared ?? SessionSharedState(sessionId: sessionId)),
       _viewport = ValueNotifier(
         initialViewport ??
             WindowViewportState(
               viewportId: viewportId,
               kind: kind,
               slot: slot,
               epoch: epoch,
             ),
       ) {
    _sub = transport.incoming.listen(_onEnvelope);
  }

  final String sessionId;
  final String viewportId;
  final ViewportKind kind;
  final int slot;
  final int epoch;
  final SessionIpcTransport transport;
  final ValueChanged<String>? onSessionClosed;
  final Duration commandTimeout;

  final ValueNotifier<SessionSharedState> _shared;
  final ValueNotifier<WindowViewportState> _viewport;
  final _pendingReplies = <String, Completer<void>>{};
  final _iconCache = <String, Uint8List>{};
  StreamSubscription<SessionIpcEnvelope>? _sub;
  int _seq = 0;
  int _reqSeq = 0;
  bool _disposed = false;
  bool _attached = false;

  bool get attached => _attached;

  @override
  ValueListenable<SessionSharedState> get shared => _shared;

  @override
  ValueListenable<WindowViewportState> get viewport => _viewport;

  int _nextSeq() => ++_seq;

  /// Sends `viewport.attach` and awaits the initial `state.snapshot` from the coordinator.
  Future<void> connect() async {
    if (_disposed) return;
    final reqId = 'attach-${++_reqSeq}';
    final completer = Completer<void>();
    _pendingReplies[reqId] = completer;
    await transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'viewport.attach',
        requestId: reqId,
        payload: {
          'viewportId': viewportId,
          'kind': kind.name,
          'slot': slot,
          'epoch': epoch,
        },
      ),
    );
    await completer.future.timeout(
      commandTimeout,
      onTimeout: () {
        _pendingReplies.remove(reqId);
      },
    );
  }

  void _onEnvelope(SessionIpcEnvelope envelope) {
    if (_disposed || envelope.sessionId != sessionId) return;
    switch (envelope.type) {
      case 'state.snapshot':
        _attached = true;
        final nextShared = SessionSharedState.fromJson(envelope.payload['shared']);
        _shared.value = nextShared;
        final rawVp = envelope.payload['viewport'];
        final iconKey = rawVp is Map ? rawVp['iconKey'] as String? ?? '' : '';
        final parsed = WindowViewportState.fromJson(
          rawVp,
          cachedIcon: iconKey.isNotEmpty ? _iconCache[iconKey] : null,
        );
        if (parsed != null) {
          if (parsed.iconKey.isNotEmpty && parsed.iconBytes != null) {
            _iconCache[parsed.iconKey] = parsed.iconBytes!;
          }
          _viewport.value = parsed.copyWith(
            stats: parsed.streamStats.mergeWithShared(
              nextShared.sharedStats,
              isMain: parsed.kind == ViewportKind.main,
            ),
          );
        }
        _completeRequest(envelope.requestId);
      case 'state.shared':
        final nextShared = SessionSharedState.fromJson(envelope.payload);
        _shared.value = nextShared;
        final curVp = _viewport.value;
        _viewport.value = curVp.copyWith(
          stats: curVp.streamStats.mergeWithShared(
            nextShared.sharedStats,
            isMain: curVp.kind == ViewportKind.main,
          ),
        );
      case 'state.viewport':
        final iconKey = envelope.payload['iconKey'] as String? ?? '';
        final parsed = WindowViewportState.fromJson(
          envelope.payload,
          cachedIcon: iconKey.isNotEmpty ? _iconCache[iconKey] : null,
        );
        if (parsed != null) {
          if (parsed.iconKey.isNotEmpty && parsed.iconBytes != null) {
            _iconCache[parsed.iconKey] = parsed.iconBytes!;
          }
          _viewport.value = parsed.copyWith(
            stats: parsed.streamStats.mergeWithShared(
              _shared.value.sharedStats,
              isMain: parsed.kind == ViewportKind.main,
            ),
          );
        }
      case 'state.stats':
        final targetId = envelope.payload['viewportId'] as String?;
        if (targetId != null && targetId != viewportId) return;
        final streamStats = WindowStreamStats.fromJson(envelope.payload['streamStats']);
        final sharedStats = remoteStatsFromJson(envelope.payload['sharedStats']);
        _shared.value = _shared.value.copyWith(sharedStats: sharedStats);
        final curVp = _viewport.value;
        _viewport.value = curVp.copyWith(
          streamStats: streamStats,
          stats: streamStats.mergeWithShared(
            sharedStats,
            isMain: curVp.kind == ViewportKind.main,
          ),
        );
      case 'cmd.reply':
        _completeRequest(
          envelope.requestId,
          error: envelope.payload['ok'] == false
              ? (envelope.payload['error'] as String? ?? 'command_failed')
              : null,
        );
      case 'session.closed':
        final reason = envelope.payload['reason'] as String? ?? 'main_closed';
        onSessionClosed?.call(reason);
    }
  }

  void _completeRequest(String? requestId, {String? error}) {
    if (requestId == null) return;
    final completer = _pendingReplies.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    if (error != null) {
      completer.completeError(StateError(error));
    } else {
      completer.complete();
    }
  }

  @override
  Future<void> dispatch(SessionCommand command) async {
    if (_disposed) return;
    final reqId = 'cmd-${++_reqSeq}';
    final completer = Completer<void>();
    _pendingReplies[reqId] = completer;
    await transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'cmd',
        requestId: reqId,
        payload: command.toJson(),
      ),
    );
    await completer.future.timeout(
      commandTimeout,
      onTimeout: () {
        _pendingReplies.remove(reqId);
      },
    );
  }

  @override
  void reportViewportMetrics({
    required double width,
    required double height,
    required double scale,
    required bool fullScreen,
    required bool visible,
  }) {
    if (_disposed) return;
    unawaited(
      transport.send(
        SessionIpcEnvelope(
          sessionId: sessionId,
          seq: _nextSeq(),
          type: 'viewport.metrics',
          payload: {
            'viewportId': viewportId,
            'width': width,
            'height': height,
            'scale': scale,
            'fullScreen': fullScreen,
            'visible': visible,
          },
        ),
      ),
    );
  }

  @override
  Future<void> detach({required String reason}) async {
    if (_disposed) return;
    await transport.send(
      SessionIpcEnvelope(
        sessionId: sessionId,
        seq: _nextSeq(),
        type: 'viewport.detach',
        payload: {'viewportId': viewportId, 'reason': reason},
      ),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final c in _pendingReplies.values) {
      if (!c.isCompleted) c.complete();
    }
    _pendingReplies.clear();
    unawaited(_sub?.cancel());
    transport.dispose();
    _shared.dispose();
    _viewport.dispose();
  }
}
