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

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:openremote_native/openremote_native.dart';

/// One owner for the main Android window. Session pages take precedence even
/// while connecting, or when their own choice is the system default.
class UiRefresh with WidgetsBindingObserver {
  UiRefresh(this.request);

  static final instance = UiRefresh((hz) {
    unawaited(OpenRemoteNative.preferRefreshRate(hz));
  });

  final void Function(int) request;
  Timer? _idle;
  int _sessions = 0;
  bool _visible = true;

  void install() {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    binding.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent ||
          event is PointerMoveEvent ||
          event is PointerSignalEvent ||
          event is PointerPanZoomUpdateEvent) {
        activity();
      }
    });
    // Tickers schedule the next transient callback before the persistent
    // phase. Covers flings, nested navigators and non-pointer animations
    // without scheduling any additional frames ourselves.
    binding.addPersistentFrameCallback((_) {
      if (binding.transientCallbackCount > 0) activity();
    });
  }

  void activity() {
    if (!_visible || _sessions > 0) return;
    // The plugin picks the highest same-resolution mode <= the given limit.
    if (_idle == null) request(0x7fffffff);
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 1500), _release);
  }

  void _release() {
    if (_idle == null) return;
    _idle!.cancel();
    _idle = null;
    request(0);
  }

  void enterSession() {
    _sessions++;
    _release();
  }

  void leaveSession() {
    _sessions--;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (!_visible) _release();
  }
}
