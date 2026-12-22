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

import '../incoming.dart';
import '../mock.dart';
import '../session_window.dart';
import '../state.dart';
import 'session_control.dart';

/// What `open-remote ctl` can do with the running app. Main window only; session
/// commands (`session.*`) go to the session's own engine when it runs in a
/// separate window.
class CtlService {
  CtlService(this.state);
  final AppState state;

  static const version = 1;

  Future<Object?> run(String cmd, Map<String, Object?> args) async {
    switch (cmd) {
      case 'status':
        return {
          'version': version,
          'signedIn': state.loggedIn,
          'user': state.userName,
          'server': state.server,
          'thisDevice': state.client.device?.id,
          'controlled': state.controlled,
          if (state.supportsLan)
            'lan': {
              'ready': state.lan.ready,
              'visible': state.lan.visible,
              'identityUnavailable': state.lan.identityUnavailable,
              'discoveryFailed': state.lan.discoverFailed,
              'nearby': state.nearby.length,
              'paired': state.lan.paired.length,
            },
          'sessions': await _sessionInfos(),
        };
      case 'devices':
        return [for (final d in state.devices) _device(d)];
      case 'connect':
        return _connect(args);
      case 'disconnect':
        final device = await _session(args['device'] as String?);
        if (SessionControl.devices.contains(device)) {
          await SessionControl.handle({'device': device, 'cmd': 'session.close'});
        } else {
          await closeRemoteSession(state, device);
        }
        return {'closed': device};
    }
    if (cmd.startsWith('session.')) {
      final device = await _session(args['device'] as String?);
      final request = {'device': device, 'cmd': cmd, 'args': args};
      if (SessionControl.devices.contains(device)) return SessionControl.handle(request);
      return sessionWindowControl(device, request);
    }
    throw CtlError('未知命令 $cmd');
  }

  Map<String, Object?> _device(MockDevice d) => {
        'id': d.id,
        'name': d.name,
        'platform': d.platform.name,
        'presence': d.presence.name,
        'controlPresence': d.controlPresence.name,
        'accepts': d.remote?.accepts ?? d.controllable,
        'os': d.os,
        'thisDevice': d.isThis,
        'inSession': d.inSession,
        if (state.supportsLan) ...{
          'accountDevice': state.hasAccountDevice(d.id),
          'paired': state.lan.paired.containsKey(d.id),
          'lanBusy': state.localSession(d),
          'nearby': state.lan.seen.containsKey(d.id),
          'lanReachable': state.lan.access(d.id) != null,
          'preferLan': !d.isThis && state.useLan(d.id),
        },
      };

  /// [query]: a device id, its exact name, or a unique part of the name.
  MockDevice _resolve(String? query) {
    if (query == null || query.isEmpty) throw CtlError('缺少设备（id 或名称，用 devices 查看）');
    final all = state.devices;
    for (final d in all) {
      if (d.id == query) return d;
    }
    final exact = all.where((d) => d.name == query).toList();
    if (exact.length == 1) return exact.single;
    final q = query.toLowerCase();
    final partial = all.where((d) => d.name.toLowerCase().contains(q)).toList();
    if (partial.length == 1) return partial.single;
    if (partial.isEmpty) throw CtlError('找不到设备 $query');
    throw CtlError('有多台设备匹配 $query：${partial.map((d) => d.name).join('、')}');
  }

  Future<List<String>> _openSessions() async => {...SessionControl.devices, ...await sessionWindowDevices()}.toList();

  /// The session [query] names, or the only open one.
  Future<String> _session(String? query) async {
    final open = await _openSessions();
    if (query == null || query.isEmpty) {
      if (open.length == 1) return open.single;
      throw CtlError(open.isEmpty ? '当前没有远控会话' : '有多个会话，请指定设备：${open.join('、')}');
    }
    if (open.contains(query)) return query;
    final id = _resolve(query).id;
    if (!open.contains(id)) throw CtlError('没有和 $query 的会话');
    return id;
  }

  Future<List<Object?>> _sessionInfos() async => [
        for (final device in await _openSessions()) await _info(device),
      ];

  Future<Object?> _info(String device) async {
    final request = {'device': device, 'cmd': 'session.info'};
    try {
      if (SessionControl.devices.contains(device)) return await SessionControl.handle(request);
      return await sessionWindowControl(device, request);
    } on CtlError catch (e) {
      // The window is still starting.
      return {'device': device, 'phase': 'starting', 'error': e.message};
    }
  }

  Future<Object?> _connect(Map<String, Object?> args) async {
    if (!state.showDevices) throw CtlError('还没有登录');
    final device = _resolve(args['device'] as String?);
    if (!state.loggedIn && !state.useLan(device.id)) {
      throw CtlError('局域网设备未配对或不在线');
    }
    if (device.isThis) throw CtlError('不能连接本机');
    if (state.sessionUnavailable(device)) {
      throw CtlError(state.localSession(device) ? '设备正在局域网中使用' : '设备正通过账号连接');
    }
    if (!device.controllable) throw CtlError('${device.name} 不在线');
    final context = rootNavigatorKey.currentContext;
    if (context == null) throw CtlError('主窗口还没准备好');
    final view = args['view'] == true;
    unawaited(openRemoteSession(context, device, view: view));
    if (args['wait'] == false) return {'device': device.id, 'phase': 'starting'};
    final timeout = Duration(seconds: (args['timeout'] as num?)?.toInt() ?? 30);
    final deadline = DateTime.now().add(timeout);
    Object? last;
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!(await _openSessions()).contains(device.id)) continue;
      last = await _info(device.id);
      final phase = (last as Map?)?['phase'];
      if (phase == 'streaming') return last;
      if (phase == 'failed' || phase == 'ended') {
        throw CtlError('连接失败：${last?['error'] ?? phase}');
      }
    }
    throw CtlError('等待画面超时（${timeout.inSeconds} 秒），最后状态：${(last as Map?)?['phase'] ?? '未打开'}');
  }
}
