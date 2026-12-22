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

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../lan_ui.dart';

import 'package:openremote_ui/openremote_ui.dart';

import '../pages/account_security.dart';
import '../pages/login.dart';
import '../state.dart';
import '../strings.dart';
import 'settings_dialog.dart';
import 'update_about_dialogs.dart';

/// Account popover anchored to the avatar button.
void showAccountPopover(BuildContext anchor) {
  showOUPopover<void>(
    anchor,
    builder: (context) {
      final s = S.of(context);
      final t = context.or.text;
      final g = AppScope.of(context);
      if (!g.loggedIn) {
        return ORPopoverCard(
          width: 260,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ORAvatar(size: 52),
              const SizedBox(height: ORSpace.md),
              Text(s.guest, style: t.headline),
              const SizedBox(height: 2),
              Text(g.supportsLan ? s.lanHint : s.guestHint, style: t.caption),
              const SizedBox(height: ORSpace.lg),
              ORButton(
                label: s.loginNow,
                expand: true,
                onPressed: () {
                  Navigator.pop(context);
                  openLogin(anchor);
                },
              ),
            ],
          ),
        );
      }
      return ORPopoverCard(
        width: 280,
        padding: const EdgeInsets.all(ORSpace.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(ORSpace.sm),
              child: Row(
                children: [
                  ORAvatar(
                    initials: g.userName.isEmpty
                        ? null
                        : g.userName.characters.first.toUpperCase(),
                    size: 44,
                  ),
                  const SizedBox(width: ORSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          g.userName,
                          style: t.headline,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          g.connected
                              ? '${s.serverLabel} ${Uri.parse(g.server).authority}'
                              : '${s.accountId} 10086',
                          style: t.caption,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
              child: ORKeyValueList(
                dense: true,
                entries: [
                  (
                    s.devicesUsed,
                    switch (g.deviceUsage) {
                      (final n, final max) => '$n / $max',
                      null => '—',
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: ORSpace.xs),
            const ORDivider(),
            const SizedBox(height: ORSpace.xs),
            ORListRow(
              title: s.accountSecurity,
              icon: AppIcons.manageAccounts,
              onTap: () {
                Navigator.pop(context);
                if (g.connected) unawaited(openAccountSecurity(anchor));
              },
            ),
            ORListRow(
              title: s.signOut,
              icon: AppIcons.logout,
              destructive: true,
              onTap: () async {
                Navigator.pop(context);
                if (await confirmAccountExit(anchor, g)) g.loggedIn = false;
              },
            ),
          ],
        ),
      );
    },
  );
}

/// Main app menu anchored to the hamburger button.
void showAppMenu(BuildContext anchor) {
  final s = S.of(anchor);
  final g = AppScope.of(anchor);
  void after(void Function() f) {
    Navigator.pop(anchor);
    f();
  }

  showOUPopover<void>(
    anchor,
    builder: (context) {
      return ORMenuPanel(
        width: 220,
        entries: [
          ORMenuItem(
            label: s.settings,
            icon: AppIcons.settings,
            shortcut: defaultTargetPlatform == TargetPlatform.macOS
                ? '⌘,'
                : 'Ctrl+,',
            onTap: () => after(() => showSettingsDialog(anchor)),
          ),
          const ORMenuDivider(),
          ORMenuItem(
            label: s.about,
            icon: AppIcons.info,
            onTap: () => after(() => showAboutOUDialog(anchor)),
          ),
          ORMenuItem(
            label: s.checkUpdate,
            icon: AppIcons.systemUpdate,
            badge: g.updateAvailable ? s.newBadge : null,
            onTap: () => after(() => showUpdateDialog(anchor)),
          ),
        ],
      );
    },
  );
}
