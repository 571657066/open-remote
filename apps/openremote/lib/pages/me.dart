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

import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../dialogs/update_about_dialogs.dart';
import '../file_transfer/mobile_downloads.dart';
import '../state.dart';
import '../strings.dart';
import '../utility_windows.dart';
import 'account_security.dart';
import 'login.dart';
import 'qr_approval.dart';
import 'settings.dart';

/// Phone "我的" tab for a self-hosted setup: account header with the scan
/// button (signs in a desktop by its QR code), account/server/files rows,
/// and the app's demo switches at the bottom.
class MePage extends StatelessWidget {
  const MePage({super.key, required this.openSettings});
  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final m = context.or.metrics;
    final c = context.or.colors;
    final t = context.or.text;
    final g = AppScope.of(context);
    Widget row(IconData icon, String title, {String? value, VoidCallback? onTap}) => ORListRow(
      icon: icon,
      plainIcon: true,
      title: title,
      showChevron: true,
      trailing: value == null
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 170),
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: t.label.copyWith(color: c.textTertiary),
              ),
            ),
      onTap: onTap ?? () {},
    );

    final scan = g.loggedIn && canScanLoginQr
        ? ORGlassBarButton.icon(
            'qrcode.viewfinder',
            ORIconButton(
              icon: ORIcons.scan,
              tooltip: s.scanQr,
              size: ORHeaderSize.action,
              iconSize: ORHeaderSize.icon,
              onPressed: () =>
                  Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => const QrApprovalPage())),
            ),
          )
        : null;
    return ORHomePage.profile(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: EdgeInsets.fromLTRB(m.pagePadding, ORSpace.inset, m.pagePadding, ORSpace.xl),
            children: [
              ORProfileHeader(
                avatarSize: 64,
                title: g.loggedIn ? g.userName : s.tapToLogin,
                subtitle: g.loggedIn
                    ? s.myAccount
                    : g.supportsLan
                    ? s.lanHint
                    : s.loginToSync,
                trailing: scan,
                onTap: g.loggedIn ? () => openAccountSecurity(context) : () => openLogin(context),
              ),
              const SizedBox(height: ORSpace.lg),
              ORListGroup(
                radius: ORRadius.md,
                dividerIndent: ORListRow.plainIconIndent,
                children: [
                  if (g.loggedIn)
                    ORListRow(
                      icon: AppIcons.notifications,
                      plainIcon: true,
                      title: s.messageCenter,
                      showChevron: true,
                      trailing: g.unreadNotificationCount > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: c.danger,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '${g.unreadNotificationCount}',
                                style: t.caption.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : null,
                      onTap: () => unawaited(openMessageCenter(context)),
                    ),

                  row(
                    AppIcons.dns,
                    s.server,
                    value: g.supportsLan && g.server.isEmpty && !g.loggedIn
                        ? s.lanServerOptional
                        : serverLabel(s, g),
                    onTap: () => editServer(context),
                  ),
                  row(
                    ORIcons.received,
                    s.downloadedFiles,
                    onTap: () => unawaited(openDownloads(context)),
                  ),
                ],
              ),
              const SizedBox(height: ORSpace.lg),
              ORListGroup(
                radius: ORRadius.md,
                dividerIndent: ORListRow.plainIconIndent,
                children: [
                  row(ORIcons.settings, s.settings, onTap: openSettings),
                  ORListRow(
                    icon: AppIcons.info,
                    plainIcon: true,
                    title: s.about,
                    showChevron: true,
                    trailing: g.updateAvailable
                        ? Container(
                            key: const ValueKey('me-about-update-dot'),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: c.danger, shape: BoxShape.circle),
                          )
                        : null,
                    onTap: () => unawaited(showAboutOUDialog(context)),
                  ),
                ],
              ),
              const SizedBox(height: ORSpace.xxl),
              if (AppState.demoMode) const DemoSection(),
            ],
          ),
        ),
      ),
    );
  }
}
