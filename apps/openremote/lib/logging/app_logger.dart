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

import 'dart:io';
import 'dart:ui'
    show AppLifecycleState, FramePhase, FrameTiming, PlatformDispatcher;

import 'package:flutter/services.dart' show MethodChannel;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart'
    show WidgetsBindingObserver, WidgetsBinding;
import 'package:openremote_native/diagnostic_io.dart';

import 'ui_jank_monitor.dart';

class AppLogger with WidgetsBindingObserver {
  static final _instance = AppLogger();
  static final frames = UiJankMonitor(onBurst: (kv) => log('jank_burst', kv));
  static String? Function()? stall;
  // Each desktop session window owns its own Flutter engine.
  static void Function()? finishViewer;

  static Future<void> closeSession() async {
    if (!_started) return;
    finishViewer?.call();
    await DiagnosticIO.instance.drain();
  }
  static bool get enabled => _started;
  static bool _started = false;

  static void start() {
    if (kIsWeb || _started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_instance);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _startWriter().ignore();
    log('start');
  }

  static void log(String event, [Map<String, Object> kv = const {}]) {
    if (!_started) return;
    DiagnosticIO.instance.event(event, kv, error: event == 'session_error');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    log(state.name);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      DiagnosticIO.instance.flush();
    }
  }

  static Future<void> _startWriter() async {
    final mobile = Platform.isIOS || Platform.isAndroid;
    final path = mobile
        ? await const MethodChannel('openremote_native')
              .invokeMethod<String>('logDirectory')
        : desktopLogs;
    await DiagnosticIO.instance.start(path, mobile: mobile);
  }

  static void _timings(List<FrameTiming> frames) {
    final hz =
        PlatformDispatcher.instance.views.firstOrNull?.display.refreshRate ??
        60;
    for (final f in frames) {
      AppLogger.frames.sample(
        f.timestampInMicroseconds(FramePhase.vsyncStart) ~/ 1000,
        f.buildDuration.inMicroseconds,
        f.rasterDuration.inMicroseconds,
        f.totalSpan.inMicroseconds,
        f.vsyncOverhead.inMicroseconds,
        hz,
      );
    }
  }
}
