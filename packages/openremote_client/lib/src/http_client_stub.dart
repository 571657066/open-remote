// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:http/http.dart' as http;

class ProxySettings {
  String mode = 'none';
  String authority = '';
}

String? parseHttpProxyAuthority(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'http://$trimmed',
  );
  if (uri == null || uri.host.isEmpty || !uri.hasPort || uri.port <= 0 || uri.port > 65535) {
    return null;
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '$host:${uri.port}';
}

/// Browsers choose proxies themselves.
http.Client createHttpClient(
  bool Function(String host) isPrivateHost,
  ProxySettings proxy,
) => http.Client();
