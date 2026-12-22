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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'macos_app.dart';
import 'strings.dart';

/// At most one notice per remote desktop session, including reconnections.
class AWDLNotice {
  AWDLNotice({bool viewer = false})
    : _suppressLocal = viewer && AWDLGuide.supported;

  final bool _suppressLocal;
  bool _localRisk = false;
  bool _remoteRisk = false;
  bool? _shownForLocal;
  VoidCallback? _dismiss;

  bool get pending => _shownForLocal == null && (_localRisk || _remoteRisk);

  bool receive(Map<String, Object?> event) {
    // Setup is handled by the main window before opening the remote desktop.
    if (event['kind'] == 'local-awdl-risk' && _suppressLocal) {
      return true;
    }
    final local = switch (event['kind']) {
      'local-awdl-risk' => true,
      'awdl-risk' => false,
      _ => null,
    };
    if (local == null) return false;
    final risk = event['awdlRisk'];
    if (risk is! bool) return true;
    if (local) {
      _localRisk = risk;
    } else {
      _remoteRisk = risk;
    }
    if (!risk && _shownForLocal == local) close();
    return true;
  }

  void show(BuildContext context) {
    if (!pending) return;
    final local = _localRisk;
    final s = S.of(context);
    _dismiss = showOUToast(
      context,
      s.awdlWifiWarning(local: local),
      actionLabel: s.close,
      onAction: close,
    );
    if (_dismiss != null) _shownForLocal = local;
  }

  void close() {
    _dismiss?.call();
    _dismiss = null;
    _localRisk = false;
    _remoteRisk = false;
  }
}

/// Both entry points run on the main engine, which owns the macOS app channel.
abstract final class AWDLGuide {
  static const _key = 'mac.awdlGuide';
  static const _reminder = 'beforeSession';
  static const _done = 'done';
  static Future<void>? _active;

  static bool get supported => MacApp.supported;

  static Future<void> onLogin(BuildContext context) =>
      _show(context, first: true);

  static Future<void> beforeSession(BuildContext context) =>
      _show(context, first: false);

  static Future<void> _show(BuildContext context, {required bool first}) {
    if (!supported) return Future.value();
    return _active ??= _offer(context, first: first).whenComplete(() {
      _active = null;
    });
  }

  static Future<void> _offer(
    BuildContext context, {
    required bool first,
  }) async {
    final s = S.of(context);
    try {
      final store = await SharedPreferences.getInstance();
      final stage = store.getString(_key);
      if (first ? stage != null : stage != _reminder) return;
      final prefs = await MacApp.preferences();
      if (prefs.awdlHelper == MacAWDLHelper.ready ||
          (first && !prefs.pauseAWDL)) {
        await store.setString(_key, _done);
        return;
      }
      if (!context.mounted) return;
      final choice = showOUDialog<bool>(
        context,
        barrierDismissible: false,
        builder: (ctx) => ORDialog(
          title: s.macAWDLLocalRisk,
          showClose: false,
          actions: [
            ORButton(
              label: s.macAWDLNotNow,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(ctx, false),
            ),
            ORButton(
              label: s.macEnableAWDL,
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
          child: Text(
            [
              s.macAWDLAuthorization,
              s.macAWDLEffects,
              first ? s.macAWDLFirstHint : s.macAWDLGuideHint,
            ].join('\n\n'),
            style: ctx.or.text.body,
          ),
        ),
      );
      // Consume the appearance immediately, including an app quit mid-dialog.
      await store.setString(_key, first ? _reminder : _done);
      final enable = await choice == true;
      final result = await MacApp.setPauseAWDL(enable, s.macAWDLAuthorization);
      if (enable && result.awdlHelper == MacAWDLHelper.ready) {
        if (first) await store.setString(_key, _done);
      } else if (enable && result.pauseAWDL) {
        // A cancelled admin prompt returns the unchanged preferences.
        await MacApp.setPauseAWDL(false, s.macAWDLAuthorization);
      }
    } on Exception {
      if (context.mounted) showOUToast(context, s.macSettingsFailed);
    }
  }
}
