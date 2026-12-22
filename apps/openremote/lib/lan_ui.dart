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

import 'chrome.dart' show ToolbarActions;
import 'incoming.dart' show rootNavigatorKey;
import 'lan_directory.dart';
import 'macos_app.dart';
import 'mock.dart';
import 'pages/controlled.dart' show platformOf;
import 'pages/qr_approval.dart' show canScanQr, openQrScanner;
import 'qr_pairing_code.dart' show lanPairingQr;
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
                    Text(
                      s.lanPairHint,
                      style: ctx.or.text.caption,
                      textAlign: TextAlign.center,
                    ),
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

/// Keep the first-run sheet and a host's QR dialog open while the peer is
/// confirming. A failed or cancelled pairing must leave the list usable.
Future<void> _untilPaired(
  BuildContext context, {
  required WidgetBuilder builder,
  bool sheet = false,
}) {
  final known = AppScope.of(context).lan.paired.keys.toSet();
  Widget content(BuildContext ctx) {
    final lan = AppScope.of(ctx).lan;
    if (ModalRoute.isCurrentOf(ctx) == true &&
        lan.paired.keys.any((id) => !known.contains(id))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ctx.mounted && ModalRoute.of(ctx)?.isCurrent == true) {
          Navigator.of(ctx).pop();
        }
      });
    }
    return builder(ctx);
  }

  return sheet
      ? showOUSheet<void>(context, builder: content)
      : showOUDialog<void>(context, builder: content);
}

Future<void> showLanPairing(BuildContext context) {
  final s = S.of(context);
  final mobile = context.or.metrics.isMobileLayout;
  return _untilPaired(
    context,
    sheet: mobile,
    builder: (ctx) => mobile
        ? SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.lanPairTitle,
                  style: ctx.or.text.headline,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: ORSpace.md),
                const _LanList(),
                const SizedBox(height: ORSpace.xs),
                ORButton(
                  label: s.close,
                  variant: ORButtonVariant.ghost,
                  expand: true,
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
          )
        : ORDialog(
            title: s.lanPairTitle,
            width: 480,
            closeTooltip: s.close,
            child: const _LanList(),
          ),
  );
}

/// The desktop sidebar opens this page once a device or account is present.
class LanPairingPage extends StatelessWidget {
  const LanPairingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ColoredBox(
      color: context.or.colors.surface,
      child: Column(
        children: [
          ORTopBar(
            title: Text(s.lanPairTitle, style: context.or.text.headline),
            actions: const [ToolbarActions()],
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(context.or.metrics.pagePadding),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: const _LanList(),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LanList extends StatelessWidget {
  const _LanList();

  @override
  Widget build(BuildContext context) {
    final g = AppScope.of(context);
    final s = S.of(context), lan = g.lan, peers = g.nearby;
    final failed = lan.failed || lan.discoverFailed || lan.identityUnavailable;
    final info = lan.identityUnavailable
        ? s.lanKeyUnavailable
        : lan.failed
        ? s.lanFailure
        : lan.discoverFailed
        ? s.lanDiscoveryFailure
        : lan.ready
        ? s.lanEmpty
        : s.lanSearching;
    final text = context.or.text;
    final showCode = lan.ready && lan.visible && lan.addresses.isNotEmpty;
    final canPair = lan.ready && lan.pairing == null;
    final mobile = context.or.metrics.isMobileLayout || canScanQr;
    final rows = <Widget>[
      for (final p in peers)
        ORDeviceRow(
          name: p.name,
          platform: platformOf(p.platform),
          presence: ORPresence.online,
          subtitle: mobile ? null : s.platformLabel(p.platform),
          trailing: ORButton(
            label: lan.pairing == p.id ? s.lanPairing : s.lanPair,
            size: ORButtonSize.small,
            variant: mobile ? ORButtonVariant.ghost : ORButtonVariant.primary,
            onPressed: canPair ? () => lan.pair(p) : null,
          ),
        ),
      if (peers.isEmpty || failed)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(ORSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!failed) ...[
                Icon(
                  Icons.lan_outlined,
                  color: context.or.colors.textSecondary,
                  size: 24,
                ),
                const SizedBox(height: ORSpace.sm),
              ],
              Text(
                info,
                style: !failed ? text.bodyStrong : text.label,
                textAlign: TextAlign.center,
              ),
              if (!failed) ...[
                const SizedBox(height: ORSpace.xs),
                Text(
                  s.lanSearchHint,
                  style: text.label,
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
    ];
    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          flex: 2,
          child: ORButton(
            label: s.scanQr,
            icon: ORIcons.scan,
            variant: ORButtonVariant.ghost,
            onPressed: () => openQrScanner(context),
          ),
        ),
        const SizedBox(height: 16, child: ORDivider(vertical: true)),
        Flexible(
          flex: 4,
          child: ORButton(
            label: s.lanEnterAddress,
            icon: Icons.keyboard_outlined,
            variant: ORButtonVariant.ghost,
            onPressed: canPair ? () => showLanAddress(context, lan) : null,
          ),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(child: Text(s.lanNearby, style: text.bodyStrong)),
                  if (peers.isNotEmpty) ...[
                    const SizedBox(width: ORSpace.xs),
                    Text('${peers.length}', style: text.label),
                  ],
                ],
              ),
            ),
            ORButton(
              label: s.lanSearchAgain,
              icon: ORIcons.refresh,
              variant: ORButtonVariant.ghost,
              size: ORButtonSize.small,
              onPressed: lan.refresh,
            ),
          ],
        ),
        const SizedBox(height: ORSpace.sm),
        if (mobile) ...[
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const ORDivider(indent: 52),
            rows[i],
          ],
        ] else
          ORListGroup(children: rows),
        if (peers.isNotEmpty && !failed) ...[
          const SizedBox(height: ORSpace.sm),
          Text(
            s.lanChoose,
            style: text.label,
            textAlign: mobile ? TextAlign.center : TextAlign.start,
          ),
        ],
        if (canScanQr) ...[
          const SizedBox(height: ORSpace.sm),
          const ORDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: ORSpace.xs),
            child: actions,
          ),
        ] else ...[
          const SizedBox(height: ORSpace.xl),
          Text(s.lanOtherMethods, style: text.bodyStrong),
          const SizedBox(height: ORSpace.md),
          ORListGroup(
            dividerIndent: context.or.metrics.isMobileLayout
                ? ORListRow.plainIconIndent
                : ORSpace.lg + 24 + ORSpace.md,
            children: [
              if (lan.visible)
                ORListRow(
                  icon: AppIcons.qrCode,
                  plainIcon: true,
                  title: s.lanPairOptions,
                  subtitle: showCode ? s.lanShowCodeHint : s.lanNoAddress,
                  showChevron: showCode,
                  onTap: showCode ? () => _showLanCode(context, lan) : null,
                ),
              ORListRow(
                icon: Icons.keyboard_outlined,
                plainIcon: true,
                title: s.lanEnterAddress,
                subtitle: s.lanAddressHint,
                showChevron: true,
                onTap: canPair ? () => showLanAddress(context, lan) : null,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

Future<void> _showLanCode(BuildContext context, LanDirectory lan) {
  final s = S.of(context);
  var index = 0;
  return _untilPaired(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final ips = lan.addresses;
        final visible = lan.ready && lan.visible && ips.isNotEmpty;
        return ORDialog(
          title: s.lanPairOptions,
          closeTooltip: s.close,
          width: 420,
          child: !visible
              ? Text(s.lanNoAddress, style: ctx.or.text.label)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ORQrPlaceholder(
                      size: 176,
                      data: lanPairingQr(ips[index % ips.length]),
                      expired: false,
                      expiredLabel: s.refresh,
                    ),
                    TextButton(
                      onPressed: ips.length > 1
                          ? () => update(() => index = (index + 1) % ips.length)
                          : null,
                      child: Text(ips[index % ips.length]),
                    ),
                    Text(s.lanShowCodeHint, style: ctx.or.text.label),
                  ],
                ),
        );
      },
    ),
  );
}

Future<void> showLanAddress(BuildContext context, LanDirectory lan) {
  final s = S.of(context);
  String address = '';
  String? error;
  return showOUDialog<void>(
    context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        void submit() {
          if (!lan.ready || lan.pairing != null) {
            update(
              () => error = lan.pairing != null ? s.lanPairing : s.lanFailure,
            );
          } else if (!lan.addAddress(address)) {
            update(() => error = s.lanInvalidAddress);
          } else {
            Navigator.pop(ctx);
          }
        }

        return ORDialog(
          title: s.lanEnterAddress,
          width: 420,
          closeTooltip: s.cancel,
          actions: [
            ORButton(
              label: s.cancel,
              variant: ORButtonVariant.secondary,
              onPressed: () => Navigator.pop(ctx),
            ),
            ORButton(label: s.add, onPressed: submit),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s.lanAddressHint, style: ctx.or.text.label),
              const SizedBox(height: ORSpace.md),
              ORTextField(
                autofocus: true,
                placeholder: '192.168.1.10:52100',
                onChanged: (value) {
                  address = value;
                  if (error != null) update(() => error = null);
                },
                onSubmitted: (_) => submit(),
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
        );
      },
    ),
  );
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
