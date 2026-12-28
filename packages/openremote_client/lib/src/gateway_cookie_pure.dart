// SPDX-License-Identifier: GPL-3.0-only
// Copyright (c) 2026 OpenRemote contributors. No warranty.

/// Pure matching helper shared by [gatewayCookieFor] and unit tests: extracts
/// the gateway Cookie header to send for [uri] from a decoded cache entry.
String matchGatewayCookie(Map<String, Object?>? entry, Uri uri) {
  if (entry == null) return '';
  final rawCookie = entry['cookie'];
  if (rawCookie is! String || rawCookie.isEmpty) return '';
  final baseStr = (entry['server'] is String && (entry['server'] as String).isNotEmpty)
      ? entry['server'] as String
      : entry['origin'];
  if (baseStr is! String) return '';
  final bu = Uri.tryParse(baseStr);
  if (bu == null || bu.host.isEmpty) return '';

  String authority(Uri u) {
    final scheme = u.scheme.toLowerCase();
    final port = u.port;
    if (port == 0 || (scheme == 'https' && port == 443) || (scheme == 'http' && port == 80)) {
      return u.host.toLowerCase();
    }
    return '${u.host.toLowerCase()}:$port';
  }

  if (authority(uri) != authority(bu)) return '';
  final prefix = bu.path.replaceAll(RegExp(r'/+$'), '');
  if (prefix.isNotEmpty) {
    if (uri.path != prefix && !uri.path.startsWith('$prefix/')) return '';
  }

  final parts = <String>[];
  for (final seg in rawCookie.split(';')) {
    final t = seg.trim();
    if (t.startsWith('fnwg_token=') || t.startsWith('ost=')) parts.add(t);
  }
  if (parts.isNotEmpty) return parts.join('; ');
  for (final seg in rawCookie.split(';')) {
    final t = seg.trim();
    if (t.startsWith('fnos-token=')) return t;
  }
  return '';
}
