// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:openremote_native/diagnostic_io.dart';
import 'package:openremote_native/openremote_native.dart';

/// The helper uses stdin for credentials and commands, and stdout for events.
abstract class FilesProcess {
  static bool get mobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<FilesProcess> start(String command, String server) =>
      mobile &&
          (command == 'files-client' ||
              command == 'terminal-client' ||
              command == 'lan')
      ? _MobileFilesProcess.start(server, command != 'files-client')
      : _DesktopFilesProcess.start(command, server);

  Stream<Map<String, dynamic>> get events;
  void send(Map<String, Object?> command);
  void stop();
}

class _DesktopFilesProcess implements FilesProcess {
  _DesktopFilesProcess(this._process, String command)
    : _ownedByWindow =
          _windowOwnedCommands.contains(command) &&
          Platform.isMacOS &&
          Platform.environment['FLUTTER_TEST'] != 'true' {
    captureHelper(_process, command);
    _process.stdin.done.ignore();
    if (_ownedByWindow) {
      unawaited(OpenRemoteNative.registerHelperPid(_process.pid));
      _process.exitCode
          .then((_) => unawaited(OpenRemoteNative.unregisterHelperPid(_process.pid)))
          .ignore();
    }
  }

  static const _windowOwnedCommands = {'files-client', 'terminal-client'};

  final Process _process;
  final bool _ownedByWindow;
  bool _stopping = false;

  static Future<FilesProcess> start(String command, String server) async {
    final helper = await OpenRemoteNative.helperInfo();
    if (helper == null) throw const FileHelperUnavailable();
    const excluded = {
      'http_proxy',
      'https_proxy',
      'all_proxy',
      'openremote_host_key',
      'openremote_turn_secret',
      'open_uu_host_key',
      'open_uu_turn_secret',
    };
    final environment = {
      for (final entry in {
        ...Platform.environment,
        ...helper.environment,
      }.entries)
        if (!excluded.contains(entry.key.toLowerCase())) entry.key: entry.value,
    };
    return _DesktopFilesProcess(
      await Process.start(
        helper.path,
        [command, '-server', server],
        environment: {...environment, ...helperEnvironment},
        includeParentEnvironment: false,
      ),
      command,
    );
  }

  @override
  Stream<Map<String, dynamic>> get events => _process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .map((line) => jsonDecode(line) as Map<String, dynamic>);

  @override
  void send(Map<String, Object?> command) {
    if (_stopping) return;
    _process.stdin.writeln(jsonEncode(command));
  }

  @override
  void stop() {
    if (_stopping) return;
    try {
      send({'kind': 'stop'});
    } on StateError {
      // The process may have closed stdin before the exit event arrived.
    }
    _stopping = true;
    if (_ownedByWindow) {
      unawaited(OpenRemoteNative.unregisterHelperPid(_process.pid));
    }
    _process.stdin.close().ignore();
    _process.exitCode
        .timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            _process.kill(ProcessSignal.sigkill);
            return -1;
          },
        )
        .ignore();
  }
}

class _MobileFilesProcess implements FilesProcess {
  _MobileFilesProcess(this.id);

  static const _channel = MethodChannel('openremote_native/files');
  static final _processes = <String, _MobileFilesProcess>{};
  static var _next = 0;
  final String id;
  final _events = StreamController<Map<String, dynamic>>();
  bool _stopped = false;

  static Future<FilesProcess> start(String server, bool terminal) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'filesEvent') return;
      final arguments = call.arguments as Map;
      final process = _processes[arguments['id']];
      if (process == null) return;
      final body = arguments['body'];
      if (body is String) {
        try {
          process._events.add(jsonDecode(body) as Map<String, dynamic>);
        } on FormatException catch (error) {
          process._events.addError(error);
        }
      } else {
        process.stop();
      }
    });
    final id = 'files-${++_next}';
    final process = _MobileFilesProcess(id);
    _processes[id] = process;
    try {
      await _channel.invokeMethod<void>('filesStart', {
        'id': id,
        'server': server,
        if(terminal) 'terminal': true,
      });
      return process;
    } catch (_) {
      process.stop();
      rethrow;
    }
  }

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  void send(Map<String, Object?> command) {
    if (_stopped) return;
    unawaited(
      _channel
          .invokeMethod<void>('filesSend', {
            'id': id,
            'body': jsonEncode(command),
          })
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace trace) {
              if (!_stopped) _events.addError(error, trace);
            },
          ),
    );
  }

  @override
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _processes.remove(id);
    _events.close().ignore();
    _channel.invokeMethod<void>('filesStop', {'id': id}).ignore();
  }
}

class FileHelperUnavailable implements Exception {
  const FileHelperUnavailable();
}
