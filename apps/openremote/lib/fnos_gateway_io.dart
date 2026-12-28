// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:openremote_native/openremote_native.dart';

class FnosGatewayStatus {
  const FnosGatewayStatus({this.loggedIn = false, this.username = '', this.server = '', this.origin = ''});
  final bool loggedIn;
  final String username;
  final String server;
  final String origin;
}

class FnosGatewayLoginResult {
  const FnosGatewayLoginResult(this.ok, [this.error = '']);
  final bool ok;
  final String error;
}

String _filePath() {
  final env = Platform.environment['OPENREMOTE_GATEWAY_FILE'];
  if (env != null && env.trim().isNotEmpty) return env.trim();
  final m = Platform.environment;
  final String? base;
  if (Platform.isMacOS) {
    base = m['HOME'] == null ? null : '${m['HOME']}/Library/Application Support';
  } else if (Platform.isWindows) {
    base = m['APPDATA'];
  } else {
    base = m['XDG_CONFIG_HOME'] ?? (m['HOME'] == null ? null : '${m['HOME']}/.config');
  }
  if (base == null || base.isEmpty) return '';
  return '$base${Platform.pathSeparator}OpenRemote${Platform.pathSeparator}fnos-gateway.json';
}

Future<FnosGatewayStatus> readFnosGatewayStatus() async {
  try {
    final p = _filePath();
    if (p.isEmpty) return const FnosGatewayStatus();
    final f = File(p);
    if (!f.existsSync()) return const FnosGatewayStatus();
    final m = jsonDecode(await f.readAsString());
    if (m is! Map) return const FnosGatewayStatus();
    final cookie = (m['cookie'] as String?) ?? '';
    return FnosGatewayStatus(
      loggedIn: cookie.isNotEmpty,
      username: (m['username'] as String?) ?? '',
      server: (m['server'] as String?) ?? '',
      origin: (m['origin'] as String?) ?? '',
    );
  } catch (_) {
    return const FnosGatewayStatus();
  }
}

Future<FnosGatewayLoginResult> loginFnosGateway({
  required String server,
  required String username,
  required String password,
  String otp = '',
}) async {
  final helper = await OpenRemoteNative.helperInfo();
  if (helper == null) {
    return const FnosGatewayLoginResult(false, '未找到本目录下的 open-remote.exe 组件，请完整解压客户端包');
  }
  Process? process;
  try {
    process = await Process.start(
      helper.path,
      const ['fnos-auth', 'login'],
      environment: helper.environment,
    );
    final stdoutFuture = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    final stderrFuture = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
    process.stdin.writeln(jsonEncode({
      'server': server,
      'username': username,
      'password': password,
      'otp': otp,
    }));
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 55));
    final out = (await stdoutFuture).trim();
    await stderrFuture;

    Map<String, Object?>? lastJson;
    for (final line in out.split('\n').reversed) {
      final t = line.trim();
      if (t.startsWith('{') && t.endsWith('}')) {
        try {
          final decoded = jsonDecode(t);
          if (decoded is Map) {
            lastJson = decoded.cast<String, Object?>();
            break;
          }
        } catch (_) {}
      }
    }
    if (code == 0 && lastJson != null && lastJson['ok'] == true) {
      return const FnosGatewayLoginResult(true);
    }
    final errMsg = (lastJson?['error'] as String?) ?? '';
    if (errMsg.isNotEmpty) return FnosGatewayLoginResult(false, errMsg);
    return FnosGatewayLoginResult(false, '飞牛登录组件异常退出（退出码 $code）');
  } on TimeoutException {
    process?.kill();
    return const FnosGatewayLoginResult(false, '登录飞牛超时，请检查当前网络能否访问飞牛地址');
  } catch (e) {
    process?.kill();
    return FnosGatewayLoginResult(false, '调用飞牛登录组件失败：$e');
  }
}

Future<bool>? _silentRefreshInFlight;
DateTime _lastSilentRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);

/// Re-authenticates to fnOS using the credentials already cached in
/// fnos-gateway.json, coalescing concurrent callers so only one helper process
/// runs at a time. Returns true when a fresh cookie has been saved.
Future<bool> refreshFnosGatewaySilently(Uri uri) async {
  final running = _silentRefreshInFlight;
  if (running != null) return running;
  if (DateTime.now().difference(_lastSilentRefreshAt).inSeconds < 15) {
    return true;
  }
  final completer = Completer<bool>();
  _silentRefreshInFlight = completer.future;
  try {
    final p = _filePath();
    if (p.isEmpty) {
      completer.complete(false);
      return await completer.future;
    }
    final raw = jsonDecode(await File(p).readAsString());
    if (raw is! Map) {
      completer.complete(false);
      return await completer.future;
    }
    final server = (raw['server'] as String?) ?? '';
    final username = (raw['username'] as String?) ?? '';
    final password = (raw['password'] as String?) ?? '';
    final su = Uri.tryParse(server);
    if (su == null || username.isEmpty || password.isEmpty) {
      completer.complete(false);
      return await completer.future;
    }
    final sameHost = su.scheme == uri.scheme &&
        su.host.toLowerCase() == uri.host.toLowerCase() &&
        (su.port == uri.port || (su.hasPort == false && uri.hasPort == false));
    final basePath = su.path.replaceAll(RegExp(r'/$'), '');
    final pathOk = basePath.isEmpty ||
        uri.path == basePath ||
        uri.path.startsWith('$basePath/');
    if (!sameHost || !pathOk) {
      completer.complete(false);
      return await completer.future;
    }
    final result = await loginFnosGateway(
      server: server,
      username: username,
      password: password,
    );
    if (result.ok) {
      _lastSilentRefreshAt = DateTime.now();
    }
    completer.complete(result.ok);
  } catch (_) {
    if (!completer.isCompleted) completer.complete(false);
  } finally {
    _silentRefreshInFlight = null;
  }
  return completer.future;
}

Future<bool> clearFnosGateway() async {
  try {
    final p = _filePath();
    if (p.isEmpty) return false;
    final f = File(p);
    if (await f.exists()) await f.delete();
    return true;
  } catch (_) {
    return false;
  }
}
