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
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:openremote_ui/openremote_ui.dart';

import 'incoming.dart' show rootNavigatorKey;
import 'lan_directory.dart';
import 'macos_app.dart';
import 'mock.dart';
import 'pages/controlled.dart' show platformOf;
import 'pages/qr_approval.dart' show canScanLoginQr;
import 'state.dart';
import 'strings.dart';

Future<bool> _confirm(
  BuildContext context,
  String title,
  String text,
  String action, {
  bool danger = false,
}) async {
  final s = S.of(context);
  return await showOUDialog<bool>(
        context,
        builder: (ctx) => ORDialog(
          title: title,
          width: 420,
          closeTooltip: s.cancel,
          actions: [
            ORButton(
              label: s.cancel,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(ctx, false),
            ),
            ORButton(
              label: action,
              variant: danger
                  ? ORButtonVariant.danger
                  : ORButtonVariant.primary,
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
          child: Text(text, style: ctx.or.text.body),
        ),
      ) ??
      false;
}

Future<bool> confirmAccountExit(BuildContext context, AppState g) async {
  if (!g.supportsLan || g.lan.paired.isEmpty) return true;
  final s = S.of(context);
  final kept = g.lan.paired.values
      .where((p) => p.desktop)
      .map((p) => p.alias ?? p.name)
      .toList();
  final names = kept.take(3).join('、') + (kept.length > 3 ? '…' : '');
  return _confirm(
    context,
    s.signOut,
    s.lanExit(names),
    s.signOut,
    danger: true,
  );
}

void installLanDialogs(AppState state) {
  final lan = state.lan;
  lan.approveCatalog = (name) async {
    final context = rootNavigatorKey.currentContext;
    if (context == null) return false;
    final s = S.of(context);
    if (MacApp.supported) unawaited(MacApp.showIncomingRequest());
    return _confirm(context, s.quickLaunch, s.lanShareApps(name), s.accept);
  };
  lan.pairingFailed = () {
    final context = rootNavigatorKey.currentContext;
    if (context != null) {
      final s = S.of(context);
      showOUToast(
        context,
        lan.identityUnavailable ? s.lanKeyUnavailable : s.lanFailure,
      );
    }
  };
  lan.confirm = (peer, code, incoming) async {
    final nav = rootNavigatorKey.currentState;
    if (nav == null) return false;
    if (incoming && MacApp.supported) unawaited(MacApp.showIncomingRequest());
    final s = S.of(nav.context);
    Route<bool>? route;
    void close() {
      final r = route;
      if (r != null && r.isActive) nav.removeRoute(r, false);
    }

    lan.dismiss = close;
    try {
      return await showOUDialog<bool>(
            nav.context,
            builder: (ctx) {
              route = ModalRoute.of<bool>(ctx);
              return ORDialog(
                title: s.lanCompare,
                width: 420,
                closeTooltip: s.deny,
                actions: [
                  ORButton(
                    label: s.deny,
                    variant: ORButtonVariant.secondary,
                    onPressed: () => Navigator.pop(ctx, false),
                  ),
                  ORButton(
                    label: s.lanMatch,
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ],
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      peer.name,
                      style: ctx.or.text.title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: ORSpace.sm),
                    Text(
                      s.lanVerify,
                      style: ctx.or.text.body,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: ORSpace.xl),
                    Text(
                      '${code.substring(0, 3)} ${code.substring(3)}',
                      style: ctx.or.text.headline.copyWith(
                        fontSize: 30,
                        letterSpacing: 4,
                      ),
                    ),
                    const SizedBox(height: ORSpace.lg),
                    Text(s.lanPairHint, style: ctx.or.text.caption),
                  ],
                ),
              );
            },
          ) ??
          false;
    } finally {
      if (lan.dismiss == close) lan.dismiss = null;
    }
  };
}

class LanBadge extends StatelessWidget {
  const LanBadge({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      color: context.or.colors.surfaceMuted,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      S.of(context).lanOnly,
      style: context.or.text.caption.copyWith(
        fontSize: 11,
        color: context.or.colors.textSecondary,
      ),
    ),
  );
}

/// First launch uses the same device list as a returning user. No setup page.
class NearbyDevices extends StatelessWidget {
  const NearbyDevices({super.key, this.manage = false});
  final bool manage;

  @override
  Widget build(BuildContext context) {
    final g = AppScope.of(context);
    if (!g.supportsLan) return const SizedBox.shrink();
    final s = S.of(context), lan = g.lan, nearby = g.nearby;
    final first = !g.loggedIn && g.devices.isEmpty;
    final showHelp = lan.failed || lan.discoverFailed;
    if (!first && !manage && nearby.isEmpty && !showHelp) {
      return const SizedBox.shrink();
    }
    final mobile = context.or.metrics.isMobileLayout;
    final info = lan.identityUnavailable
        ? s.lanKeyUnavailable
        : lan.failed
        ? s.lanFailure
        : lan.discoverFailed
        ? s.lanDiscoveryFailure
        : s.lanSearching;
    final canScan = canScanLoginQr && lan.ready;
    final canShow = lan.ready && lan.visible && lan.addresses.isNotEmpty;
    final actions = Wrap(
      alignment: WrapAlignment.center,
      spacing: ORSpace.sm,
      runSpacing: ORSpace.sm,
      children: [
        if (canScan)
          ORButton(
            icon: ORIcons.scan,
            label: s.lanScan,
            variant: nearby.isEmpty
                ? ORButtonVariant.primary
                : ORButtonVariant.secondary,
            onPressed: () => scanLan(context, lan),
          ),
        if (lan.ready)
          ORButton(
            icon: canShow ? AppIcons.qrScan : AppIcons.dns,
            label: canShow ? s.lanPairOptions : s.lanEnterAddress,
            variant: !canScan && nearby.isEmpty
                ? ORButtonVariant.primary
                : ORButtonVariant.secondary,
            onPressed: () => showLanAddress(context, lan),
          ),
        if (nearby.isNotEmpty || !first || !lan.ready)
          ORIconButton(
            icon: ORIcons.refresh,
            tooltip: s.refresh,
            onPressed: lan.refresh,
          ),
      ],
    );

    final rows = [
      for (final p in nearby)
        ORDeviceRow(
          name: p.name,
          platform: platformOf(p.platform),
          presence: ORPresence.online,
          trailing: ORButton(
            label: lan.pairing == p.id ? s.lanPairing : s.lanPair,
            size: ORButtonSize.small,
            variant: first
                ? ORButtonVariant.primary
                : ORButtonVariant.secondary,
            onPressed: lan.pairing == null ? () => lan.pair(p) : null,
          ),
        ),
    ];
    if (first) {
      final available = rows.isNotEmpty;
      final colors = context.or.colors;
      final type = context.or.text;
      final h = MediaQuery.sizeOf(context).height;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: EdgeInsets.only(
              top: (h * (mobile ? .17 : .12) - (available ? 44 : 0))
                  .clamp(16, 180)
                  .toDouble(),
              bottom: ORSpace.xxl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LanDevicesIcon(error: showHelp && !available),
                const SizedBox(height: ORSpace.xl),
                Text(
                  available
                      ? s.lanNearby
                      : showHelp
                      ? s.lanCheck
                      : s.lanFirst,
                  style: type.headline,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: ORSpace.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 345),
                  child: Text(
                    available ? s.lanChoose : info,
                    style: type.body.copyWith(
                      color: colors.textSecondary,
                      height: 1.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: ORSpace.xl),
                if (available) ...[
                  ORListGroup(children: rows),
                  const SizedBox(height: ORSpace.lg),
                ],
                actions,
                if (lan.ready && !available) ...[
                  const SizedBox(height: ORSpace.sm),
                  ORButton(
                    icon: ORIcons.refresh,
                    label: s.lanSearchAgain,
                    variant: ORButtonVariant.ghost,
                    size: ORButtonSize.small,
                    onPressed: lan.refresh,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: ORSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rows.isNotEmpty)
            ORCollapsibleGroup(
              title: s.lanNearby,
              count: rows.length,
              trailingChevron: mobile,
              child: ORListGroup(children: rows),
            )
          else if (showHelp)
            Text(
              info,
              style: context.or.text.label,
              textAlign: TextAlign.center,
            ),
          if (manage || showHelp)
            Padding(
              padding: const EdgeInsets.only(top: ORSpace.md),
              child: actions,
            ),
        ],
      ),
    );
  }
}

class _LanDevicesIcon extends StatelessWidget {
  const _LanDevicesIcon({required this.error});
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = context.or.colors;
    return ExcludeSemantics(
      child: SizedBox(
        width: 108,
        height: 78,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 78,
              height: 78,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(AppIcons.desktop, size: 48, color: colors.accent),
            ),
            Positioned(
              bottom: 3,
              right: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.background, width: 3),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    error ? AppIcons.linkOff : AppIcons.link,
                    size: 18,
                    color: colors.onAccent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> scanLan(BuildContext context, LanDirectory lan) async {
  var done = false;
  final raw = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (c) => Scaffold(
        appBar: ORTopBar.page(title: Text(S.of(c).scanQr)),
        body: MobileScanner(
          onDetect: (capture) {
            if (done) return;
            final raw = capture.barcodes.firstOrNull?.rawValue;
            if (raw == null) return;
            done = true;
            Navigator.pop(c, raw);
          },
        ),
      ),
    ),
  );
  if (!context.mounted || raw == null) return;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'openremote' ||
      uri.host != 'lan' ||
      !lan.addAddress(uri.queryParameters['address'] ?? '')) {
    showOUToast(context, S.of(context).lanFailure);
  }
}

Future<void> showLanAddress(BuildContext context, LanDirectory lan) async {
  final s = S.of(context);
  final address = TextEditingController();
  String? error;
  final ips = lan.addresses;
  var index = 0;
  try {
    await showOUDialog<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => ORDialog(
          title: ips.isNotEmpty && lan.visible ? s.lanPairOptions : s.lanAdd,
          width: 420,
          closeTooltip: s.cancel,
          actions: [
            ORButton(
              label: s.cancel,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(ctx),
            ),
            ORButton(
              label: s.add,
              onPressed: () {
                if (lan.addAddress(address.text)) {
                  Navigator.pop(ctx);
                  return;
                }
                update(() => error = s.lanInvalidAddress);
              },
            ),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ips.isNotEmpty && lan.visible) ...[
                ORQrPlaceholder(
                  size: 176,
                  data: Uri(
                    scheme: 'openremote',
                    host: 'lan',
                    queryParameters: {'address': ips[index]},
                  ).toString(),
                  expired: false,
                  expiredLabel: s.refresh,
                ),
                TextButton(
                  onPressed: ips.length > 1
                      ? () => update(() => index = (index + 1) % ips.length)
                      : null,
                  child: Text(ips[index]),
                ),
              ],
              Text(s.lanAddressHint, style: ctx.or.text.label),
              const SizedBox(height: ORSpace.md),
              ORTextField(
                controller: address,
                placeholder: '192.168.1.10:52100',
              ),
              if (error != null)
                Text(
                  error!,
                  style: ctx.or.text.caption.copyWith(
                    color: ctx.or.colors.danger,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  } finally {
    address.dispose();
  }
}

class LanInfo extends StatelessWidget {
  const LanInfo(this.device, {super.key});
  final MockDevice device;
  @override
  Widget build(BuildContext context) {
    final g = AppScope.of(context), s = S.of(context);
    if (!g.supportsLan || device.isThis) return const SizedBox.shrink();
    final p = g.lan.paired[device.id], found = g.lan.seen[device.id];
    if (p == null && found == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: ORSpace.md),
      child: ORListGroup(
        children: [
          ORListRow(
            title: s.lanPairTitle,
            subtitle: p == null
                ? s.lanNotPaired
                : found != null && !p.trusted
                ? s.lanPairRevoked
                : g.loggedIn
                ? s.lanPaired
                : s.lanPairedHere,
            trailing: ORButton(
              label: p == null ? s.lanPair : s.lanForget,
              size: ORButtonSize.small,
              variant: ORButtonVariant.secondary,
              onPressed: () async {
                if (p == null) {
                  if (found != null) g.lan.pair(found);
                  return;
                }
                if (await _confirm(
                      context,
                      s.lanForget,
                      s.lanForgetText(device.name),
                      s.lanForget,
                      danger: true,
                    ) &&
                    context.mounted) {
                  g.forgetLan(device.id);
                  Navigator.pop(context);
                }
              },
            ),
          ),
          if (p != null && g.lan.port > 0)
            ORListRow(
              title: s.lanAutomatic,
              subtitle: s.lanAutomaticHint,
              trailing: ORSwitch(
                value: p.automatic,
                onChanged: (v) async {
                  if (!v ||
                      await _confirm(
                        context,
                        s.lanAutomatic,
                        s.lanAllow(device.name),
                        s.accept,
                        danger: true,
                      )) {
                    if (context.mounted) g.lan.automatic(p, v);
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}
