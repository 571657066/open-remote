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
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../lan_ui.dart';
import '../mock.dart';
import '../state.dart';
import '../strings.dart';
import 'controlled.dart';
import 'login.dart';

/// Phone "可控设备": big title, "全部设备" pill, online and offline groups of
/// wallpaper cards.
class DeviceListPage extends StatelessWidget {
  const DeviceListPage({
    super.key,
    required this.onOpen,
    required this.onOpenControlled,
    this.onOpenAll,
  });

  final ValueChanged<MockDevice> onOpen;
  final VoidCallback onOpenControlled;
  final VoidCallback? onOpenAll;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final m = context.or.metrics;
    final g = AppScope.of(context);
    final devices = g.remoteControlDevices;
    final online = devices.where((d) => d.controlPresence != ORPresence.offline).toList();
    final offline = devices.where((d) => d.controlPresence == ORPresence.offline).toList();
    final showPairedOffline = online.isEmpty &&
        offline.any((d) => g.lan.paired.containsKey(d.id));

    return LayoutBuilder(
      builder: (context, box) {
        final columns = box.maxWidth >= 900
            ? 3
            : box.maxWidth >= 600
            ? 2
            : 1;
        Widget cards(List<MockDevice> list) => LayoutBuilder(
          builder: (context, bounds) {
            final width = (bounds.maxWidth - ORSpace.cardGap * (columns - 1)) / columns;
            return Wrap(
              spacing: ORSpace.cardGap,
              runSpacing: ORSpace.cardGap,
              children: [
                for (final d in list)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      identifier: d.controllable ? 'or-device-${d.id}' : null,
                      child: ORDeviceThumbCard(
                        vertical: columns > 1,
                        name: d.name,
                        platform: d.platform,
                        trailing: g.controlling(d) || d.beingControlled
                            ? const DeviceConnectionBadge(count: 1)
                            : g.showLanBadge(d.id)
                            ? const LanBadge()
                            : null,
                        presence: d.controlPresence,
                        statusLabel: d.controlPresence == ORPresence.busy ? s.busy : s.online,
                        wallpaperSeed: d.seed,
                        expectsWallpaper: g.expectsWallpaper(d),
                        wallpaper: switch (AppScope.of(context).wallpaperOf(d)) {
                          final b? => MemoryImage(b),
                          null => null,
                        },
                        onTap: () => onOpen(d),
                      ),
                    ),
                  ),
              ],
            );
          },
        );

        return ORHomePage(
          title: s.controllableDevices,
          action: ORGlassBarButton(
            label: s.allDevices,
            onPressed: onOpenAll,
            // Keep the full header action tappable around the compact visual.
            fallback: TextButton(
              onPressed: onOpenAll,
              style: TextButton.styleFrom(
                foregroundColor: c.textPrimary,
                textStyle: t.label.copyWith(fontSize: 13),
                padding: EdgeInsets.zero,
              ),
              child: Container(
                constraints: const BoxConstraints(minWidth: 88, minHeight: 28),
                padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
                decoration: BoxDecoration(
                  color: c.surfaceMuted,
                  borderRadius: BorderRadius.circular(ORRadius.pill),
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(ORDeviceCenterIcons.devices, size: 16),
                      const SizedBox(width: ORSpace.xs),
                      Text(s.allDevices),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child: ORDeviceCenterIconScope(
            child: ORPullToRefresh(
              onRefresh: () async {
                if (g.supportsLan) g.lan.refresh();
                await g.refreshDevices();
              },
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      m.pagePadding,
                      ORHeaderSize.homeInset,
                      m.pagePadding,
                      ORSpace.xl,
                    ),
                    children: [
                      if (AppScope.of(context).controlled) ...[
                        PhoneControlledBar(onOpen: onOpenControlled),
                        const SizedBox(height: ORSpace.lg),
                      ],
                      if (g.deviceSyncFailure case final failure?) ...[
                        DeviceSyncNotice(failure: failure),
                        const SizedBox(height: ORSpace.md),
                      ],
                      if (g.refreshingDirectory)
                        ORLoadingState(
                          padding: online.isEmpty && offline.isEmpty
                              ? const EdgeInsets.only(top: 80)
                              : const EdgeInsets.only(bottom: ORSpace.sm),
                          size: online.isEmpty && offline.isEmpty ? 28 : 20,
                          strokeWidth: online.isEmpty && offline.isEmpty ? 2.4 : 2,
                          message: online.isEmpty && offline.isEmpty
                              ? s.loadingDevices
                              : s.refreshingDirectory,
                        ),
                      if (!g.refreshingDirectory &&
                          g.loggedIn &&
                          g.connected &&
                          g.deviceSyncFailure == null &&
                          online.isEmpty &&
                          offline.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 80),
                          child: OREmptyState(
                            icon: ORDeviceCenterIcons.devicesOther,
                            title: s.noControllableDevices,
                            message: g.supportsLan ? s.lanEmptyAccountHint : s.noControllableDevicesHint,
                          ),
                        )
                      else if (online.isNotEmpty || offline.isNotEmpty) ...[
                        if (online.isNotEmpty || !g.supportsLan)
                          ORCollapsibleGroup(
                            key: const ValueKey('online-devices'),
                            title: s.onlineDevices,
                            count: online.length,
                            trailingChevron: true,
                            child: cards(online),
                          ),
                        if ((online.isNotEmpty && offline.isNotEmpty) || !g.supportsLan)
                          const SizedBox(height: ORSpace.lg),
                        if (offline.isNotEmpty || !g.supportsLan)
                          ORCollapsibleGroup(
                            key: ValueKey(showPairedOffline ? 'offline-paired' : 'offline-devices'),
                            title: s.offlineDevices,
                            count: offline.length,
                            initiallyExpanded: showPairedOffline,
                            trailingChevron: true,
                            child: cards(offline),
                          ),
                      ],
                      if (g.supportsLan) ...[
                        if (devices.isNotEmpty) ...[
                          const SizedBox(height: ORSpace.inset),
                          Divider(height: 1, thickness: 0.5, color: c.border),
                          const SizedBox(height: ORSpace.sm),
                        ],
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: ORButton(
                              label: s.lanPairTitle,
                              variant: ORButtonVariant.ghost,
                              onPressed: () => showLanPairing(context),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Device refresh can be retried in place or directed at a different server.
class DeviceSyncNotice extends StatelessWidget {
  const DeviceSyncNotice({super.key, required this.failure});

  final ORClientFailure failure;

  @override
  Widget build(BuildContext context) {
    final g = AppScope.of(context);
    final s = S.of(context);
    final serverProblem = isServerConnectionFailure(failure);
    return ORInfoBanner(
      title: s.syncFailed,
      message: serverProblem ? describeFailure(s, failure) : failure.message,
      icon: ORDeviceCenterIcons.cloudOff,
      action: Wrap(
        spacing: ORSpace.sm,
        runSpacing: ORSpace.xs,
        children: [
          ORButton(
            label: s.refresh,
            variant: ORButtonVariant.ghost,
            size: ORButtonSize.small,
            onPressed: g.refreshDevices,
          ),
          if (serverProblem && !g.serverLocked)
            ORButton(
              label: s.reconfigureServer,
              variant: ORButtonVariant.secondary,
              size: ORButtonSize.small,
              onPressed: () => editServer(context),
            ),
        ],
      ),
    );
  }
}

/// Small "connections" capsule shown on a sidebar device while connected.
class DeviceConnectionBadge extends StatelessWidget {
  const DeviceConnectionBadge({super.key, required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Tooltip(
      message: S.of(context).controlledStatus,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ORRadius.sm),
          border: Border.all(color: c.accent.withValues(alpha: 0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ORRemoteScreenIcon(size: 13, color: c.accent),
            const SizedBox(width: 3),
            Text(
              '$count',
              style: context.or.text.caption.copyWith(color: c.accent, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}
