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

import '../mock.dart';
import '../state.dart';
import '../strings.dart';
import '../device_actions.dart';

/// Hardware rows shown by the device info dialog (desktop) and page (phone).
List<(String, String)> deviceSpecs(S s, MockDevice d) {
  final details = d.remote?.details;
  final memory = details?.memoryBytes;
  final software = d.remote?.software;
  final appVersion = software?.version;
  final appBuild = software?.build;
  final unavailable = s.deviceSpecUnavailable;
  return [
    if (appVersion != null)
      (s.aboutVersion, appBuild == null ? appVersion : '$appVersion ($appBuild)'),
    if (d.platform == ORDevicePlatform.windows) (s.mainboard, details?.mainboard ?? unavailable),
    (s.cpu, details?.cpu ?? unavailable),
    (s.nic, details?.network ?? unavailable),
    (s.totalMemory, memory == null ? unavailable : '${(memory / (1 << 20)).round()} MiB'),
    (s.osVersion, details?.osVersion ?? (d.os.isEmpty ? s.platformName(d.platform) : d.os)),
    (s.gpu, details?.gpu ?? unavailable),
  ];
}

/// Phone device details with management actions below the hardware.
class DeviceInfoPage extends StatelessWidget {
  const DeviceInfoPage({super.key, required MockDevice device, this.onOpenHome}) : initial = device;

  /// The device as first opened. [build] follows later account updates.
  final MockDevice initial;
  final VoidCallback? onOpenHome;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final g = AppScope.of(context);
    final device = g.devices.firstWhere((d) => d.id == initial.id, orElse: () => initial);
    final serverVersion = g.serverCompatibility?.version;
    final c = context.or.colors;
    final t = context.or.text;
    final m = context.or.metrics;
    Widget kv(String k, String v, {bool chevron = false, VoidCallback? onTap}) => ORListRow(
      title: k,
      onTap: onTap,
      showChevron: chevron,
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 220),
        child: Text(
          v,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: t.body.copyWith(color: c.textSecondary),
        ),
      ),
    );
    return Scaffold(
      backgroundColor: c.background,
      appBar: ORTopBar.page(title: Text(device.name)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.fromLTRB(m.pagePadding, ORSpace.md, m.pagePadding, ORSpace.xxl),
              children: [
                ORListGroup(
                  children: [
                    kv(
                      s.deviceName,
                      device.name,
                      chevron: true,
                      onTap: () => showRenameDeviceDialog(context, device),
                    ),
                  ],
                ),
                const SizedBox(height: ORSpace.lg),
                ORListGroup(children: [for (final (k, v) in deviceSpecs(s, device)) kv(k, v)]),
                if (!g.lanOnly(device.id) && serverVersion != null)
                  kv(s.serverVersion, serverVersion),
                if (device.supportsRemoteControl) ...[
                  const SizedBox(height: ORSpace.lg),
                  ORCardButton(
                    label: s.openDeviceHome,
                    onTap: onOpenHome ?? () => Navigator.of(context).maybePop(),
                  ),
                ],
                if (!g.lanOnly(device.id)) ...[
                  const SizedBox(height: ORSpace.lg),
                  ORCardButton(
                    label: s.deleteDevice,
                    destructive: true,
                    onTap: () async {
                      if (await showDeleteDeviceDialog(context, device) && context.mounted) {
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      }
                    },
                  ),
                ],
                if (lanDeviceAction(context, device, phone: true) case final action?) ...[
                  const SizedBox(height: ORSpace.lg),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: action,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
