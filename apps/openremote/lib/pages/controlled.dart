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

import '../chrome.dart';
import '../state.dart';
import '../strings.dart';

/// Status text is based on the permission the host actually granted.
extension IncomingStatus on AppState {
  String incomingTitle(S s) {
    if (hostRecovering) return s.waitingForReconnect;
    return incoming?.control == false ? s.sharingScreen : s.beingControlled;
  }

  String incomingCaption(S s, int count, {bool desktop = false}) {
    if (incoming?.control == false) return s.viewingOnlyHint;
    return desktop ? s.controlledByPc(count) : s.controlledBy(count);
  }
}

/// Shows the active account or LAN session and its disconnect action.
class ControlledPage extends StatelessWidget {
  const ControlledPage({
    super.key,
    this.onBack,
    this.onCollapse,
    this.fullWindow = false,
  });
  final VoidCallback? onBack;

  /// Desktop: fills the main window (no sidebar, no top bar) with an
  /// edge-to-edge banner.
  final bool fullWindow;

  /// Collapses the window back to the sidebar card (desktop).
  final VoidCallback? onCollapse;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final m = context.or.metrics;
    final c = context.or.colors;
    final t = context.or.text;
    final g = AppScope.of(context);
    void end() {
      g.endIncoming();
      onBack?.call();
    }

    final rows = controllerRows(context, onEnd: end);

    if (fullWindow && !m.isMobileLayout) {
      return ColoredBox(
        color: c.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ORControlledBanner(
              square: true,
              title: g.incomingTitle(s),
              since: g.controlledSince,
              subtitle: g.incomingCaption(s, rows.length, desktop: true),
              onCollapse: onCollapse,
              collapseTooltip: s.collapse,
              action: OROnAccentButton(
                label: s.disconnectAllRemote,
                onTap: end,
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(40, ORSpace.lg, 40, 40),
                children: [
                  ORSectionHeader(
                    title: g.incoming?.local == true
                        ? s.lanPairTitle
                        : s.accountDevices,
                  ),
                  ORListGroup(children: rows),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final list = ListView(
      padding: EdgeInsets.fromLTRB(
        m.pagePadding,
        m.isMobileLayout ? 0 : m.pagePadding,
        m.pagePadding,
        120,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ORControlledBanner(
                  title: g.incomingTitle(s),
                  since: g.controlledSince,
                  subtitle: g.incomingCaption(s, rows.length),
                  onCollapse: onCollapse,
                  collapseTooltip: s.collapse,
                  action: m.isMobileLayout
                      ? null
                      : OROnAccentButton(
                          label: s.disconnectAllRemote,
                          onTap: end,
                        ),
                ),
                if (m.isMobileLayout) ...[
                  const SizedBox(height: ORSpace.md),
                  Text(s.controlledPhoneHint, style: t.caption),
                ],
                ORSectionHeader(
                  title: g.incoming?.local == true
                      ? s.lanPairTitle
                      : s.accountDevices,
                ),
                ORListGroup(children: rows),
                if (m.isMobileLayout) ...[
                  const SizedBox(height: ORSpace.xl),
                  ORButton(
                    label: s.disconnectAllRemote,
                    variant: ORButtonVariant.danger,
                    size: ORButtonSize.large,
                    expand: true,
                    onPressed: end,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    if (m.isMobileLayout) {
      return Scaffold(
        backgroundColor: c.background,
        appBar: onBack != null
            ? ORTopBar(onBack: onBack, backTooltip: s.back)
            : null,
        body: SafeArea(top: false, child: list),
      );
    }

    return ColoredBox(
      color: c.surface,
      child: Column(
        children: [
          ORTopBar(
            onBack: onBack,
            backTooltip: s.back,
            title: Text(g.incomingTitle(s), style: t.headline),
            actions: const [ToolbarActions()],
          ),
          Expanded(child: list),
        ],
      ),
    );
  }
}

/// Slim bar pinned above phone pages while controlled.
class PhoneControlledBar extends StatelessWidget {
  const PhoneControlledBar({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final g = AppScope.of(context);
    return ORPressable(
      onTap: onOpen,
      semanticLabel: g.incomingTitle(s),
      builder: (context, _) => ORControlledBanner(
        compact: true,
        title: g.incomingTitle(s),
        since: g.controlledSince,
        subtitle: g.incomingCaption(s, g.controllerCount),
        action: const Icon(AppIcons.chevronRight, color: Colors.white),
      ),
    );
  }
}

/// Devices on this account controlling this computer (sample rows in the
/// demo).
List<Widget> controllerRows(
  BuildContext context, {
  required VoidCallback onEnd,
}) {
  final s = S.of(context);
  final g = AppScope.of(context);
  if (g.connected || g.supportsLan) {
    final session = g.incoming;
    if (session == null) return const [];
    final baseName = session.name.isEmpty
        ? (session.assist ? s.externalAssist : s.unknownDevice)
        : session.name;
    final label = session.assist
        ? (session.requesterUser.isNotEmpty
              ? '$baseName (${session.requesterUser}) · ${s.externalAssist}'
              : '$baseName · ${s.externalAssist}')
        : baseName;
    return [
      ORControllerRow(
        name: label,
        platform: platformOf(session.platform),
        mode: session.control ? s.remoteControl : s.viewing,
        durationLabel: s.connectionTime,
        since: session.since,
        disconnectLabel: s.disconnectRemote,
        onDisconnect: onEnd,
      ),
    ];
  }
  return [
    ORControllerRow(
      name: 'MacBook Air',
      platform: ORDevicePlatform.macos,
      mode: s.remoteControl,
      durationLabel: s.connectionTime,
      since: g.controlledSince,
      disconnectLabel: s.disconnectRemote,
      onDisconnect: onEnd,
    ),
    ORControllerRow(
      name: 'Android Phone',
      platform: ORDevicePlatform.android,
      mode: s.viewing,
      durationLabel: s.connectionTime,
      since: g.controlledSince,
      disconnectLabel: s.disconnectRemote,
      onDisconnect: () {},
    ),
  ];
}

ORDevicePlatform platformOf(String name) => switch (name) {
  'macos' => ORDevicePlatform.macos,
  'windows' => ORDevicePlatform.windows,
  'linux' => ORDevicePlatform.linux,
  'android' => ORDevicePlatform.android,
  'ios' => ORDevicePlatform.ios,
  'web' => ORDevicePlatform.web,
  _ => ORDevicePlatform.cloud,
};
