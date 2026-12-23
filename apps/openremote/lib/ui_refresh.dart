// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
