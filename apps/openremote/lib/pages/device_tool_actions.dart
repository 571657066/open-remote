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
import 'package:openremote_client/openremote_client.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../mock.dart';
import '../state.dart';
import '../strings.dart';
import 'device_tools.dart';

Future<bool> askDeviceToolApproval(
  BuildContext anchor,
  IncomingDeviceTool request,
) async {
  final navigator = Navigator.of(anchor, rootNavigator: true);
  Route<bool>? route;
  final timer = Timer(
    DateTime.fromMillisecondsSinceEpoch(request.expires! * 1000)
        .difference(DateTime.now()),
    () {
      if (navigator.mounted && route?.isActive == true) {
        navigator.removeRoute(route!, false);
      }
    },
  );
  try {
    return await showOUDialog<bool>(
          anchor,
          builder: (context) {
            route = ModalRoute.of<bool>(context);
            final s = S.of(context);
            final from = request.from ?? s.unknownDevice;
            final mapping = request.operation == 'map';
            final tool = request.operation == 'restart'
                ? s.restartDevice
                : s.shutdownDevice;
            return ORDialog(
              title: mapping ? s.portMapping : tool,
              closeTooltip: s.deny,
              actions: [
                ORButton(
                  label: s.deny,
                  variant: ORButtonVariant.secondary,
                  onPressed: () => Navigator.pop(context, false),
                ),
                ORButton(
                  label: s.accept,
                  variant: mapping
                      ? ORButtonVariant.primary
                      : ORButtonVariant.danger,
                  onPressed: () => Navigator.pop(context, true),
                ),
              ],
              child: Text(
                mapping
                    ? s.incomingPortMapping(from, request.port!)
                    : s.incomingPowerTool(from, tool),
                style: context.or.text.body,
              ),
            );
          },
        ) ??
        false;
  } finally {
    timer.cancel();
  }
}

Future<void> runDeviceTool(
  BuildContext context,
  MockDevice target,
  DeviceTool tool,
) async {
  final s = S.of(context);
  final state = AppScope.of(context);
  final session = state.client.session;
  final peer = state.localServices(target.id) ? state.lan.paired[target.id] : null;
  if (session == null && peer == null) return;
  if (tool != DeviceTool.wake) {
    final action = tool.label(s);
    final confirmed = await showOUDialog<bool>(
      context,
      builder: (dialogContext) => ORDialog(
        title: action,
        closeTooltip: s.cancel,
        actions: [
          ORButton(
            label: s.cancel,
            variant: ORButtonVariant.secondary,
            onPressed: () => Navigator.pop(dialogContext, false),
          ),
          ORButton(
            label: action,
            variant: ORButtonVariant.danger,
            onPressed: () => Navigator.pop(dialogContext, true),
          ),
        ],
        child: Text(s.requestPowerTool(target.name, action)),
      ),
    );
    if (confirmed != true ||
        !context.mounted ||
        (peer == null
            ? !_sameSession(state, session!)
            : state.lan.paired[target.id] != peer)) {
      return;
    }
  }
  void message(String text) {
    if (context.mounted) showOUToast(context, text);
  }

  message(tool == DeviceTool.wake ? s.sendingWake : s.waitingDeviceTool);
  try {
    if (peer != null) {
      await state.lan.call(target.id, tool.name);
    } else {
      await state.client.requestDeviceTool(target.id, tool.name);
    }
    message(tool == DeviceTool.wake ? s.wakePacketSent : s.deviceToolSent);
  } on ORClientFailure catch (error) {
    message(error.message ?? s.deviceToolFailed);
  }
}

bool _sameSession(AppState state, StoredSession expected) {
  final current = state.client.session;
  return current?.server == expected.server && current?.token == expected.token;
}
