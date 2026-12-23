// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'cli_installer_io.dart';
import 'ctl_service.dart';
import 'session_control.dart';

/// Where the app tells `open-remote ctl` its port and token. Must match
/// `ctlInfoPath` in cmd/open-remote/ctl.go (Go's os.UserConfigDir + OpenRemote).
String? ctlInfoPath() {
  final env = Platform.environment;
  final custom = env['OPENREMOTE_CTL_FILE'];
  if (custom != null && custom.isNotEmpty) return custom;
  final String? base;
  if (Platform.isMacOS) {
    base = env['HOME'] == null ? null : '${env['HOME']}/Library/Application Support';
  } else if (Platform.isWindows) {
    base = env['APPDATA'];
  } else if (Platform.isLinux) {
    base = env['XDG_CONFIG_HOME'] ?? (env['HOME'] == null ? null : '${env['HOME']}/.config');
  } else {
    base = null;
  }
  return base == null ? null : '$base${Platform.pathSeparator}OpenRemote${Platform.pathSeparator}ctl.json';
}

/// Serves [service] on 127.0.0.1 (random port) for `open-remote ctl`; every
/// request needs the random token from the info file, which only this user
/// can read. Off with OPENREMOTE_CTL=0 and under `flutter test` (tests pass
/// [infoPath] to run it anyway).
Future<void Function()?> startCtlServer(CtlService service, {String? infoPath}) async {
  final env = Platform.environment;
  if (infoPath == null && (env['OPENREMOTE_CTL'] == '0' || env['FLUTTER_TEST'] == 'true')) return null;
  if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return null;
  final path = infoPath ?? ctlInfoPath();
  if (path == null) return null;
  final random = Random.secure();
  final token = [for (var i = 0; i < 32; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  } catch (_) {
    return null;
  }
  // The app owns the loopback listener. Its PID and token outlive each
  // individual capture helper; an older listener must not retire a newer one.
  final file = File(path);
  void unpublish() {
    try {
      final current = jsonDecode(file.readAsStringSync());
      if (current is Map && current['pid'] == pid && current['token'] == token) {
        file.deleteSync();
      }
    } on FileSystemException {
      // Already removed or replaced.
    } on FormatException {
      // Not our record.
    }
  }

  server.listen(
    (request) => unawaited(_serve(service, token, request)),
    onDone: unpublish,
  );
  // Prepare permissions before writing credentials. Keep the temporary
  // file next to the destination so the rename cannot cross volumes.
  final temporary = File('$path.$pid.${random.nextInt(1 << 32)}.tmp');
  var created = false;
  try {
    await file.parent.create(recursive: true);
    await temporary.create(exclusive: true);
    created = true;
    if (!Platform.isWindows) {
      final chmod = await Process.run('chmod', ['600', temporary.path]);
      if (chmod.exitCode != 0) throw FileSystemException('chmod failed', temporary.path);
    }
    await temporary.writeAsString(jsonEncode({
      'port': server.port,
      'token': token,
      'pid': pid,
      'version': CtlService.version,
      'bin': ?openRemoteCliPath(),
    }), flush: true);
    await temporary.rename(path);
    created = false;
  } catch (_) {
    await server.close(force: true);
    return null;
  } finally {
    if (created) {
      try {
        await temporary.delete();
      } on FileSystemException {
        // Preserve the original publication error.
      }
    }
  }
  return () {
    unpublish();
    unawaited(server.close(force: true));
  };
}

Future<void> _serve(CtlService service, String token, HttpRequest request) async {
  final response = request.response..headers.contentType = ContentType.json;
  Future<void> reply(int status, Map<String, Object?> body) async {
    response.statusCode = status;
    response.write(jsonEncode(body));
    await response.close();
  }

  try {
    if (request.headers.value(HttpHeaders.authorizationHeader) != 'Bearer $token') {
      return await reply(HttpStatus.unauthorized, {'ok': false, 'error': '令牌不对（App 重启过？）'});
    }
    // Browsers send Origin; the command line does not. Refuse web pages.
    if (request.headers.value('origin') != null || request.method != 'POST' || request.uri.path != '/v1') {
      return await reply(HttpStatus.forbidden, {'ok': false, 'error': '只接受 POST /v1'});
    }
    final body = jsonDecode(await utf8.decodeStream(request)) as Map;
    final cmd = body['cmd'];
    if (cmd is! String) return await reply(HttpStatus.badRequest, {'ok': false, 'error': '缺少 cmd'});
    final args = (body['args'] as Map?)?.cast<String, Object?>() ?? const {};
    final result = await service.run(cmd, args);
    return await reply(HttpStatus.ok, {'ok': true, 'result': result});
  } on CtlError catch (e) {
    return await reply(HttpStatus.ok, {'ok': false, 'error': e.message});
  } catch (e) {
    return reply(HttpStatus.internalServerError, {'ok': false, 'error': '$e'});
  }
}
