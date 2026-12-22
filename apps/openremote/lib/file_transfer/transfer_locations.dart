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

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool get desktopReceivePicker => !kIsWeb && const {
  TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux,
}.contains(defaultTargetPlatform);

/// Where this computer saves files it receives ("文件接收位置").
///
/// The transfer window opens its local pane here, and incoming files with no
/// explicit destination land here.
abstract final class TransferLocations {
  static const _key = 'file_receive_folder';

  /// Notifies the settings page and open transfer windows in this engine.
  static final changes = ValueNotifier<String?>(null);

  static String get _home =>
      Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? '';

  static String get defaultFolder {
    final home = _home;
    if (home.isEmpty) return '';
    final separator = Platform.pathSeparator;
    return '$home${separator}Downloads${separator}OpenRemote';
  }

  static Future<String> receiveFolder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // The picker can run in a separate file-transfer engine.
      await prefs.reload();
      final saved = prefs.getString(_key);
      if (saved != null && saved.isNotEmpty) return saved;
    } catch (_) {
      // Fall back to the default when preferences are unavailable.
    }
    return defaultFolder;
  }

  static Future<void> setReceiveFolder(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, path);
    changes.value = path;
  }

  /// The receive folder, created when missing; null if it cannot be used.
  static Future<String?> ensureReceiveFolder() async {
    final folder = await receiveFolder();
    if (folder.isEmpty) return null;
    try {
      await Directory(folder).create(recursive: true);
      return folder;
    } on FileSystemException {
      return null;
    }
  }

  /// Shortens the home folder to "~" for display.
  static String display(String path) {
    final home = _home;
    if (home.isEmpty || !path.startsWith(home)) return path;
    final rest = path.substring(home.length);
    if (rest.isNotEmpty && rest[0] != '/' && rest[0] != r'\') return path;
    return '~$rest';
  }
}
