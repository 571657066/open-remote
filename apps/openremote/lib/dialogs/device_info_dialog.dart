// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';

import '../lan_ui.dart';

import 'package:openremote_ui/openremote_ui.dart';

import '../device_actions.dart';
import '../mock.dart';
import '../pages/device_info.dart';
import '../state.dart';
import '../strings.dart';

Future<void> showDeviceInfoDialog(
  BuildContext context,
  MockDevice initial,
) => showOUDialog(
  context,
  builder: (context) {
    final g = AppScope.of(context);
    final d = g.devices.firstWhere(
      (device) => device.id == initial.id,
      orElse: () => initial,
    );
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    Widget group(List<Widget> rows) => Container(
      decoration: BoxDecoration(
        color: c.surfaceMuted,
        borderRadius: BorderRadius.circular(ORRadius.md),
        border: Border.all(color: c.divider),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const ORDivider(indent: ORSpace.lg),
            rows[i],
          ],
        ],
      ),
    );
    Widget kv(String k, String v, {Widget? action}) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: ORSpace.lg,
        vertical: ORSpace.md,
      ),
      child: Row(
        crossAxisAlignment: action == null
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          SizedBox(width: 96, child: Text(k, style: t.body)),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: t.body.copyWith(color: c.textSecondary),
            ),
          ),
          if (action != null) ...[const SizedBox(width: ORSpace.md), action],
        ],
      ),
    );
    return ORDialog(
      width: 640,
      scrollBody: false,
      showClose: false,
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(ORSpace.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  group([
                    kv(
                      s.deviceName,
                      d.name,
                      action: ORButton(
                        label: s.rename,
                        variant: ORButtonVariant.secondary,
                        size: ORButtonSize.small,
                        onPressed: () async {
                          if (await showRenameDeviceDialog(context, d) &&
                              context.mounted) {
                            Navigator.pop(context);
                          }
                        },
                      ),
                    ),
                  ]),
                  const SizedBox(height: ORSpace.lg),
                  group([
                    for (final (k, v) in deviceSpecs(s, d)) kv(k, v),
                    if ((g.lanOnly(d.id)
                            ? null
                            : g.serverCompatibility?.version)
                        case final version?)
                      kv(s.serverVersion, version),
                  ]),
                ],
              ),
            ),
          ),
          const ORDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: ORSpace.xl,
              vertical: ORSpace.lg,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: ORSpace.sm,
                    runSpacing: ORSpace.sm,
                    children: [
                      if (!g.lanOnly(d.id))
                        ORButton(
                          label: s.deleteDevice,
                          variant: ORButtonVariant.secondary,
                          onPressed: () async {
                            if (await showDeleteDeviceDialog(context, d) &&
                                context.mounted) {
                              Navigator.pop(context);
                            }
                          },
                        ),
                      ?lanDeviceAction(context, d),
                    ],
                  ),
                ),
                const SizedBox(width: ORSpace.sm),
                ORButton(
                  label: s.done,
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  },
);
