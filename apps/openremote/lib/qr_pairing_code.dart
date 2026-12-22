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

import 'dart:convert';

import 'package:crypto/crypto.dart';

const qrPairingLifetime = Duration(minutes: 2);
const qrPairingPath = '/openremote/login';
const maxQrPairingAddresses = 8;
final _loginCode = RegExp(r'^[a-f0-9]{48}$');
final _keyPattern = RegExp(r'^[a-f0-9]{64}$');

String lanPairingQr(String address) => Uri(
  scheme: 'openremote',
  host: 'lan',
  queryParameters: {'address': address},
).toString();

/// Accept only a single address. The LAN directory checks the subnet, port
/// and this device's addresses before starting discovery.
String? lanAddressFromQr(Uri uri) {
  if (uri.scheme != 'openremote' ||
      uri.authority != 'lan' ||
      uri.path.isNotEmpty ||
      uri.hasFragment) {
    return null;
  }
  try {
    final query = uri.queryParametersAll;
    final values = query['address'];
    if (query.length == 1 && values != null && values.length == 1) {
      return values.single;
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

bool isQrPairingAddress(String address) {
  final parts = address.split('.');
  if (parts.length != 4) return false;
  final octets = parts.map(int.tryParse).toList();
  if (octets.any((octet) => octet == null || octet < 0 || octet > 255)) {
    return false;
  }
  if (octets.join('.') != address) return false;
  final a = octets[0]!, b = octets[1]!;
  return a == 10 ||
      a == 192 && b == 168 ||
      a == 172 && b >= 16 && b <= 31 ||
      a == 169 && b == 254 ||
      a == 100 && b >= 64 && b <= 127;
}

/// The QR shares a short-lived secret for authenticating the LAN exchange.
/// The server login token and the desktop's claim secret stay off this link.
class QrPairingCode {
  const QrPairingCode(this.addresses, this.port, this.key);

  final List<String> addresses;
  final int port;
  final String key;

  Uri get link => Uri(
    scheme: 'openremote',
    host: 'pc-login',
    queryParameters: {
      'v': '1',
      'ip': addresses.join(','),
      'p': '$port',
      'k': key,
    },
  );

  static QrPairingCode? parse(String input) {
    if (input.length > 512) return null;
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        uri.scheme != 'openremote' ||
        uri.authority != 'pc-login' ||
        uri.path.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    try {
      final query = uri.queryParametersAll;
      if (query.length != 4 ||
          query.values.any((values) => values.length != 1) ||
          query['v']?.single != '1') {
        return null;
      }
      final ips = query['ip']?.single.split(',');
      final key = query['k']?.single;
      final port = int.tryParse(query['p']?.single ?? '');
      if (ips == null ||
          ips.isEmpty ||
          ips.length > maxQrPairingAddresses ||
          !ips.every(isQrPairingAddress) ||
          key == null ||
          !_keyPattern.hasMatch(key) ||
          port == null ||
          port < 1 ||
          port > 65535) {
        return null;
      }
      return QrPairingCode(ips.toSet().toList(), port, key);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  Map<String, String> request(Uri origin) => {
    'server': origin.toString(),
    'proof': _sign(['server', origin.toString()]),
  };

  bool verifyRequest(String origin, Object? proof) =>
      _verify(['server', origin], proof);

  Map<String, String> response(Uri origin, String code) => {
    'code': code,
    'proof': _sign(['ticket', origin.toString(), code]),
  };

  String? verifyResponse(Uri origin, Object? json) {
    if (json case {'code': final String code, 'proof': final proof}
        when _loginCode.hasMatch(code) &&
            _verify(['ticket', origin.toString(), code], proof)) {
      return code;
    }
    return null;
  }

  String _sign(List<String> fields) => Hmac(
    sha256,
    ascii.encode(key),
  ).convert(utf8.encode(jsonEncode(fields))).toString();

  bool _verify(List<String> fields, Object? proof) {
    if (proof is! String || !_keyPattern.hasMatch(proof)) return false;
    final expected = _sign(fields);
    var difference = 0;
    for (var i = 0; i < expected.length; i++) {
      difference |= expected.codeUnitAt(i) ^ proof.codeUnitAt(i);
    }
    return difference == 0;
  }
}
