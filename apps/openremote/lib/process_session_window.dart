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
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:openremote_native/diagnostic_io.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef SessionWindowHandler = FutureOr<Object?> Function(
  String method,
  Object? arguments,
);

/// Windows session windows run the same executable with one engine per
/// process. The main window sends session credentials over an authenticated
/// loopback connection after launch, keeping them out of the command line.
abstract final class ProcessSessionWindows {
  static const launchArgument = '--session-window';
  static const notificationsWindowKey = '__notifications__';
  static const _utilityKeys = {notificationsWindowKey};
  static const _startupTimeout = Duration(seconds: 15);
  static final _opening = <String, Future<_WindowConnection>>{};
  static final _closed = StreamController<void>.broadcast();
  static SessionWindowHandler? onUtilityAction;
  static void Function(String deviceId)? onTerminalRefresh;

  static bool get supported =>
      !kIsWeb &&
      (Platform.isWindows || Platform.isLinux) &&
      Platform.environment['FLUTTER_TEST'] != 'true';
  static Iterable<String> get devices =>
      _opening.keys.where((k) => !_utilityKeys.contains(k) && !k.startsWith('terminal:'));
  static Iterable<String> get allWindowKeys => _opening.keys;
  static bool isOpen(String key) => _opening.containsKey(key);
  static Stream<void> get changes => _closed.stream;

  static String terminalKey(Map<String, Object?> args) {
    final id = args['terminalId'];
    final mode = args['history'] == true ? 'history' : 'live';
    return 'terminal:${args['device']}:${id == null ? 'list' : '$mode:$id'}';
  }

  static Future<void> open(
    String device,
    Map<String, Object?> arguments, {
    Map<String, String>? launchApp,
  }) async {
    final existing = _opening[device];
    if (existing != null) {
      final window = await existing;
      await OpenRemoteNative.allowSessionForeground(window.pid);
      if (arguments['type'] == 'session') await window.invoke('reopen');
      await window.invoke('show');
      if (launchApp != null) await window.invoke('launchApp', launchApp);
      return;
    }
    if (arguments['token'] case final String t when t.startsWith('lan:')) {
      _local.add(device);
    }
    await (_opening[device] = _start(device, arguments));
  }

  static Future<Object?> invoke(
    String device,
    String method, [
    Object? arguments,
  ]) async {
    final opening = _opening[device];
    if (opening == null) throw StateError('Session window closed');
    final window = await opening;
    // A close acknowledgement precedes WM_DESTROY. Stop routing the next
    // click to this worker even if Windows is still dismantling its engine.
    if (method == 'close') window.retire();
    return window.invoke(method, arguments);
  }

  // A spare has an authenticated local socket but no bootstrap arguments,
  // remote target, credentials, device permissions or viewer. Never reuse
  // a window which has been bootstrapped, even for the same device.
  static final _activeSessions = <String>{};
  static final _spare = SessionWindowReserve<_WindowConnection>(
    () => _launch(reserve: true),
    (window) => window.close().ignore(),
  );

  static final _local = <String>{};
  static bool isLocal(String key) => _local.contains(key);
  static void closeAll({bool keepLocal = false}) {
    _spare.discard();
    for (final entry in _opening.entries.toList()) {
      if (keepLocal && isLocal(entry.key)) continue;
      final opening = entry.value;
      opening.then((window) => window.invoke('close')).ignore();
    }
  }

  static Future<_WindowConnection> _start(
    String device,
    Map<String, Object?> arguments,
  ) async {
    var removed = false;
    void remove() {
      if (removed) return;
      removed = true;
      _local.remove(device);
      if (_opening.remove(device) != null) _closed.add(null);
      if (_activeSessions.remove(device) && _activeSessions.isEmpty) {
        _spare.lastSessionClosed();
      }
    }

    final session = arguments['type'] == 'session';
    _WindowConnection? connection;
    try {
      final warm = session ? await _spare.take() : null;
      connection = warm != null && warm.isOpen ? warm : await _launch();
      connection.retire = remove;
      connection.claimed = true;
      connection.route = (method, args) =>
          _route(device, arguments, method, args);
      await OpenRemoteNative.allowSessionForeground(connection.pid);
      await connection.invoke('bootstrap', arguments).timeout(_startupTimeout);
      if (session && !removed) {
        _activeSessions.add(device);
        _spare.prepare();
      }
      return connection;
    } catch (_) {
      remove();
      await connection?.close();
      rethrow;
    }
  }

  static Future<_WindowConnection> _launch({bool reserve = false}) async {
    HttpServer? server;
    Process? process;
    _WindowConnection? connection;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final random = Random.secure();
      final nonce = base64Url.encode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final connected = Completer<_WindowConnection>();
      server.listen((request) async {
        if (connected.isCompleted ||
            request.uri.path != '/session' ||
            request.headers.value('origin') != null ||
            request.headers.value(HttpHeaders.authorizationHeader) !=
                'Bearer $nonce' ||
            !WebSocketTransformer.isUpgradeRequest(request)) {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        try {
          final socket = await WebSocketTransformer.upgrade(request);
          if (connected.isCompleted) {
            await socket.close();
            return;
          }
          late final _WindowConnection channel;
          channel = _WindowConnection(
            socket,
            handle: (method, args) {
              if (method == 'closing') {
                channel.retire();
                return null;
              }
              if (!channel.claimed) throw StateError('Unassigned session');
              final route = channel.route;
              return route != null
                  ? route(method, args)
                  : _preferences(method, args);
            },
            onClose: () {},
          );
          connected.complete(channel);
        } catch (_) {
          // A failed handshake leaves the listener available for the worker.
        }
      });

      final executable = Platform.resolvedExecutable;
      process = await Process.start(executable, [
        launchArgument,
        '${server.port}',
        nonce,
      ], workingDirectory: File(executable).parent.path);
      process.stdout.drain<void>().ignore();
      captureHelper(process, 'session');
      final worker = process;

      connection = await Future.any([
        connected.future,
        worker.exitCode.then<_WindowConnection>(
          (_) => throw StateError('Session process exited'),
        ),
      ]).timeout(_startupTimeout);
      connection.pid = worker.pid;
      if (reserve) await connection.invoke('reserve');
      return connection;
    } catch (_) {
      await connection?.close();
      process?.kill();
      rethrow;
    } finally {
      await server?.close(force: true);
    }
  }

  // Terminal list windows open one window per console and route focus,
  // termination and refresh to them. Assigned when a worker is claimed,
  // because a spare is launched before its device is known.
  static FutureOr<Object?> _route(
    String device,
    Map<String, Object?> arguments,
    String method,
    Object? args,
  ) {
    // Keep consoles owned by the main process, so closing the
    // list does not tear down independent terminal windows.
    if (arguments['type'] == 'terminal') {
      final devicePrefix = 'terminal:${arguments['device']}:';
      if (method == 'terminal.open' &&
          arguments['terminalId'] == null &&
          args is Map &&
          args['terminalId'] is String) {
        final console = <String, Object?>{
          ...arguments,
          'terminalId': args['terminalId'],
          'terminalName': args['terminalName'] as String,
          'history': args['history'] == true,
        };
        final key = terminalKey(console);
        final existing = _opening[key];
        final future =
            existing ?? (_opening[key] = _start(key, console));
        return future.then((window) => window.pid);
      }
      if (method == 'terminal.focus' &&
          arguments['terminalId'] == null &&
          args is Map &&
          args['terminalId'] is String) {
        final key = terminalKey({
          ...arguments,
          'terminalId': args['terminalId'],
          'history': args['history'] == true,
        });
        final opening = _opening[key];
        if (opening == null) return false;
        return opening.then(
          (window) => window.invoke('show').then((_) => true),
        );
      }
      if (method == 'terminal.terminate' &&
          arguments['terminalId'] == null &&
          args is Map &&
          args['terminalId'] is String) {
        final key = terminalKey({
          ...arguments,
          'terminalId': args['terminalId'],
          'history': false,
        });
        final opening = _opening[key];
        if (opening == null) return false;
        return opening
            .then(
              (window) => window.invoke(
                'terminal.terminate',
                args['terminalId'],
              ),
            )
            .then((ok) => ok == true)
            .catchError((Object _) => false);
      }
      if (method == 'terminal.refresh') {
        final deviceId = arguments['device'];
        if (deviceId is String) onTerminalRefresh?.call(deviceId);
        final futures = <Future<void>>[];
        for (final entry in _opening.entries.toList()) {
          if (entry.key == device ||
              !entry.key.startsWith(devicePrefix)) {
            continue;
          }
          futures.add(
            entry.value
                .then((window) => window.invoke('terminal.refresh'))
                .then((_) {}, onError: (Object _) {}),
          );
        }
        return Future.wait(futures).then((_) => null);
      }
    }
    return _preferences(method, args);
  }

  static Future<Object?> _preferences(String method, Object? arguments) async {
    if (method.startsWith('notifications.')) {
      final handler = onUtilityAction;
      if (handler != null) return handler(method, arguments);
      return null;
    }
    if (arguments is! Map || arguments['key'] is! String) {
      throw StateError('Invalid preference');
    }
    final key = arguments['key'] as String;
    final value = arguments['value'];
    if (method == 'preference.read' && key == 'keyboard.settings') {
      return (await SharedPreferences.getInstance()).getString(key);
    }
    if (method == 'preference.write' &&
        (key.startsWith('session.') || key == 'keyboard.settings')) {
      final prefs = await SharedPreferences.getInstance();
      return switch (value) {
        bool value => prefs.setBool(key, value),
        int value => prefs.setInt(key, value),
        String value => prefs.setString(key, value),
        _ => throw StateError('Invalid session preference'),
      };
    }
    if (key.startsWith('remote.unlock.v1.')) {
      final prefs = SharedPreferencesAsync();
      switch (method) {
        case 'unlock.read':
          return prefs.getString(key);
        case 'unlock.write' when value is String:
          await prefs.setString(key, value);
          return null;
        case 'unlock.remove':
          await prefs.remove(key);
          return null;
      }
    }
    throw StateError('Unknown session preference');
  }

  static ProcessSessionChild? child;
}

/// A spare lives only while a session is active and for a short grace
/// period after the last close. Its authenticated socket owns its lifetime.
@visibleForTesting
class SessionWindowReserve<T extends Object> {
  SessionWindowReserve(this.launch, this.dispose);

  final Future<T> Function() launch;
  final void Function(T) dispose;
  Future<T?>? _pending;
  Timer? _expiry;

  void prepare() {
    _expiry?.cancel();
    _expiry = null;
    _pending ??= _tryLaunch();
  }

  void lastSessionClosed() {
    if (_pending != null) {
      _expiry ??= Timer(const Duration(seconds: 4), discard);
    }
  }

  Future<T?> _tryLaunch() async {
    try {
      return await launch();
    } catch (_) {
      // An optional spare must never fail the active session.
      return null;
    }
  }

  Future<T?> take() {
    _expiry?.cancel();
    _expiry = null;
    final next = _pending;
    _pending = null;
    return next ?? Future<T?>.value();
  }

  void discard() {
    take().then((worker) {
      if (worker != null) dispose(worker);
    }).ignore();
  }
}

class ProcessSessionChild {
  ProcessSessionChild._();

  final _assignedOrReserved = Completer<void>();
  final _arguments = Completer<Map<String, dynamic>>();
  final _handler = Completer<SessionWindowHandler>();
  late final _WindowConnection _connection;

  static Future<ProcessSessionChild> connect(
    List<String> args,
    void Function() onClose,
  ) async {
    final port = args.length == 3 ? int.tryParse(args[1]) : null;
    if (port == null || port < 1 || port > 65535) {
      throw StateError('Invalid session launch');
    }
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:$port/session',
      headers: {HttpHeaders.authorizationHeader: 'Bearer ${args[2]}'},
    ).timeout(ProcessSessionWindows._startupTimeout);
    final child = ProcessSessionChild._();
    child._connection = _WindowConnection(
      socket,
      handle: child._receive,
      onClose: onClose,
    );
    return child;
  }

  Future<Map<String, dynamic>> get arguments async {
    await _assignedOrReserved.future.timeout(ProcessSessionWindows._startupTimeout);
    return _arguments.future;
  }

  void ready(SessionWindowHandler handler) => _handler.complete(handler);

  Future<Object?> preference(String method, String key, [Object? value]) =>
      _connection.invoke(method, {'key': key, 'value': value});

  Future<Object?> invoke(String method, [Object? arguments]) =>
      _connection.invoke(method, arguments);

  Future<Object?> _receive(String method, Object? arguments) async {
    if (method == 'reserve' && !_assignedOrReserved.isCompleted) {
      _assignedOrReserved.complete();
      return null;
    }
    if (method == 'bootstrap') {
      if (!_assignedOrReserved.isCompleted) _assignedOrReserved.complete();
      _arguments.complete((arguments as Map).cast<String, dynamic>());
      await _handler.future;
      return null;
    }
    return (await _handler.future)(method, arguments);
  }
}

class _WindowConnection {
  _WindowConnection(
    this._socket, {
    required this.handle,
    required void Function() onClose,
  }) : retire = onClose {
    _socket.listen(
      _receive,
      onError: (Object _) {},
      onDone: () {
        for (final reply in _pending.values) {
          reply.completeError(StateError('Session window closed'));
        }
        _pending.clear();
        retire();
      },
    );
  }

  void Function() retire;
  bool claimed = false;
  SessionWindowHandler? route;
  bool get isOpen => _socket.readyState == WebSocket.open;
  final WebSocket _socket;
  final SessionWindowHandler handle;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 0;
  late final int pid;

  Future<Object?> invoke(String method, [Object? arguments]) async {
    if (_socket.readyState != WebSocket.open) {
      throw StateError('Session window closed');
    }
    final id = ++_nextId;
    final reply = _pending[id] = Completer<Object?>();
    try {
      _socket.add(
        jsonEncode({'id': id, 'method': method, 'arguments': arguments}),
      );
      final timeout = method == 'ctl'
          ? const Duration(minutes: 12)
          : const Duration(seconds: 15);
      return await reply.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  Future<void> close() async => _socket.close();

  Future<void> _receive(Object? data) async {
    if (data is! String) return;
    final Object? message;
    try {
      message = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (message is! Map || message['id'] is! int) return;
    final id = message['id'] as int;
    final method = message['method'];
    if (method is! String) {
      final reply = _pending.remove(id);
      if (message['ok'] == true) {
        reply?.complete(message['result']);
      } else {
        reply?.completeError(StateError('Session window command failed'));
      }
      return;
    }
    try {
      final result = await handle(method, message['arguments']);
      if (_socket.readyState == WebSocket.open) {
        _socket.add(jsonEncode({'id': id, 'ok': true, 'result': result}));
      }
    } catch (_) {
      if (_socket.readyState == WebSocket.open) {
        _socket.add(jsonEncode({'id': id, 'ok': false}));
      }
    }
  }
}
