// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:openremote_client/openremote_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device IDs only. Never persist a pasted invitation or a verification code.
class AssistRecents {
  AssistRecents(String server, String account)
    : _key =
          'assist.recent.${sha256.convert(utf8.encode(jsonEncode([server, account])))}';

  final String _key;

  Future<List<String>> read() async =>
      (await SharedPreferences.getInstance()).getStringList(_key) ?? const [];

  Future<void> record(String id) async {
    if (!isValidAssistId(id)) return;
    final prefs = await SharedPreferences.getInstance();
    final ids = {normalizeAssistId(id), ...?prefs.getStringList(_key)};
    await prefs.setStringList(_key, ids.take(20).toList());
  }

  Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
  }
}
