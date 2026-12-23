// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:openremote_client/openremote_client.dart';

import 'qr_pairing_code.dart';

const _messageLimit = 1024;
const _responseTimeout = Duration(seconds: 9);

class QrPairingListener {
  QrPairingListener._(this.code, this._server) {
    _expires = Timer(qrPairingLifetime, () => unawaited(close()));
  }

  final QrPairingCode code;
  final HttpServer _server;
  late final Timer _expires;
  Future<void>? _closing;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _expires.cancel();
    await _server.close(force: true);
  }
}

Future<QrPairingListener> openQrPairing(
  Future<String> Function(Uri) issueCode,
) async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  final addresses = interfaces
      .expand((network) => network.addresses)
      .map((address) => address.address)
      .where(isQrPairingAddress)
      .toSet()
      .take(maxQrPairingAddresses)
      .toList();
  if (addresses.isEmpty) throw StateError('No LAN address');

  final random = Random.secure();
  final key = List.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
  server.idleTimeout = const Duration(seconds: 5);
  final code = QrPairingCode(addresses, server.port, key);
  final listener = QrPairingListener._(code, server);
  final deadline = DateTime.now().add(qrPairingLifetime);

  Uri? pairedOrigin;
  Future<String>? ticket;
  server.listen((request) async {
    final reply = request.response;
    try {
      if (request.method != 'POST' || request.uri.path != qrPairingPath) {
        reply.statusCode = HttpStatus.notFound;
        return;
      }
      if (!DateTime.now().isBefore(deadline)) {
        reply.statusCode = HttpStatus.gone;
        return;
      }
      if (request.contentLength <= 0 || request.contentLength > _messageLimit) {
        reply.statusCode = HttpStatus.badRequest;
        return;
      }
      final data = await _readJson(request).timeout(const Duration(seconds: 3));
      if (data case {'server': final String address, 'proof': final proof}
          when code.verifyRequest(address, proof)) {
        final origin = OpenRemoteClient.normalizeServer(address);
        pairedOrigin ??= origin;
        if (pairedOrigin != origin) {
          reply.statusCode = HttpStatus.conflict;
          return;
        }
        ticket ??= issueCode(origin);
        final result = await ticket!;
        reply.headers.contentType = ContentType.json;
        reply.write(jsonEncode(code.response(origin, result)));
      } else {
        reply.statusCode = HttpStatus.forbidden;
      }
    } catch (_) {
      reply.statusCode = HttpStatus.badGateway;
    } finally {
      try {
        await reply.close();
      } on IOException {
        // The phone may have accepted a response from another interface.
      }
    }
  });
  return listener;
}

Future<String> joinQrPairing(QrPairingCode pairing, Uri origin) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..findProxy = (_) => 'DIRECT';
  try {
    final results = Stream.fromFutures(
      pairing.addresses.map(
        (address) => _tryPair(client, pairing, origin, address),
      ),
    );
    final code = await results.firstWhere(
      (code) => code != null,
      orElse: () => null,
    );
    if (code == null) throw StateError('No authenticated pairing reply');
    return code;
  } finally {
    client.close(force: true);
  }
}

Future<String?> _tryPair(
  HttpClient client,
  QrPairingCode pairing,
  Uri origin,
  String address,
) async {
  try {
    final uri = Uri(
      scheme: 'http',
      host: address,
      port: pairing.port,
      path: qrPairingPath,
    );
    final request = await client.postUrl(uri).timeout(_responseTimeout);
    final body = utf8.encode(jsonEncode(pairing.request(origin)));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close().timeout(_responseTimeout);
    if (response.statusCode != HttpStatus.ok) return null;
    final data = await _readJson(response).timeout(const Duration(seconds: 3));
    return pairing.verifyResponse(origin, data);
  } catch (_) {
    return null;
  }
}

Future<Object?> _readJson(Stream<List<int>> stream) async {
  final bytes = <int>[];
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > _messageLimit) {
      throw const FormatException('Pairing message too large');
    }
    bytes.addAll(chunk);
  }
  return jsonDecode(utf8.decode(bytes));
}
