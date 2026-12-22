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

import '../lan_ui.dart';

import 'package:openremote_ui/openremote_ui.dart';

import '../device_actions.dart';
import '../mock.dart';
import '../pages/device_info.dart';
import '../state.dart';
import '../strings.dart';

Future<void> showDeviceInfoDialog(BuildContext context, MockDevice initial) =>
    showOUDialog(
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
        Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ORSpace.lg,
            vertical: ORSpace.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 96, child: Text(k, style: t.body)),
              Expanded(
                child: Text(
                  v,
                  textAlign: TextAlign.right,
                  style: t.body.copyWith(color: c.textSecondary),
                ),
              ),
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
                        kv(s.deviceName, d.name),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            ORSpace.lg,
                            ORSpace.sm,
                            ORSpace.lg,
                            ORSpace.md,
                          ),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: ORButton(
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
                        ),
                      ]),
                      LanInfo(d),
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
                    if (!g.lanOnly(d.id)) ORButton(
                      label: s.deleteDevice,
                      variant: ORButtonVariant.secondary,
                      onPressed: () async {
                        if (await showDeleteDeviceDialog(context, d) &&
                            context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                    ),
                    const Spacer(),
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
