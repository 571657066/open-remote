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

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Mutable proxy configuration shared with the underlying [HttpClient].
class ProxySettings {
  /// One of `'none'`, `'system'`, or `'custom'`.
  String mode = 'none';

  /// Custom HTTP proxy `host:port` (normalized from optional `http://` prefix).
  String authority = '';
}

/// Parses a user-entered HTTP proxy string (`host:port` or `http://host:port`)
/// into `host:port`, or returns `null` when invalid.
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

/// Resolves the proxy directive for [uri], keeping loopback and private LAN
/// servers direct and applying [proxy] for public destinations.
String resolveHttpProxy(
  Uri uri,
  bool Function(String host) isPrivateHost,
  ProxySettings proxy,
) {
  if (isPrivateHost(uri.host)) return 'DIRECT';
  return switch (proxy.mode) {
    'system' => HttpClient.findProxyFromEnvironment(uri),
    'custom' when proxy.authority.isNotEmpty =>
      'PROXY ${proxy.authority}; DIRECT',
    _ => 'DIRECT',
  };
}

/// HTTP client that never sends requests for loopback or private LAN
/// servers through a proxy, and applies [proxy] for public destinations.
http.Client createHttpClient(
  bool Function(String host) isPrivateHost,
  ProxySettings proxy,
) {
  final client = HttpClient()
    ..findProxy = (uri) => resolveHttpProxy(uri, isPrivateHost, proxy);
  return IOClient(client);
}
