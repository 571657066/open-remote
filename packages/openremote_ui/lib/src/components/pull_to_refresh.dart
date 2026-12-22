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
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'loading.dart';

/// Wrap a vertical scrollable below the fixed header. The list owns the drag,
/// including when the user scrolls back to the top in the middle of a pull.
class ORPullToRefresh extends StatefulWidget {
  const ORPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  State<ORPullToRefresh> createState() => _ORPullToRefreshState();
}

class _ORPullToRefreshState extends State<ORPullToRefresh>
    with TickerProviderStateMixin {
  static const _threshold = 76.0;
  static const _rest = 64.0;
  static const _reveal = 28.0;
  late final _height = AnimationController.unbounded(vsync: this);
  late final _scale = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 130),
  );
  double _pull = 0;
  bool _vibrated = false;
  bool _refreshing = false;

  @override
  void dispose() {
    _scale.dispose();
    _height.dispose();
    super.dispose();
  }

  // Consume a reverse drag out of the revealed space before the list starts
  // scrolling. Slight reversals at the threshold must not cancel the pull.
  double _retract(double delta) {
    if (_pull == 0) return delta;
    final consumed = math.min(_pull, delta);
    _move(_pull - consumed);
    return delta - consumed;
  }

  void _move(double pull) {
    if (_pull == 0) _scale.value = 1;
    _pull = pull;
    final distance = pull * .65;
    _height.value = distance <= _threshold
        ? distance
        : _threshold + 120 * (1 - math.exp(-((distance - _threshold) / 110)));
    if (!_vibrated && _height.value >= _threshold) {
      _vibrated = true;
      unawaited(HapticFeedback.lightImpact());
    }
  }

  bool _scroll(ScrollNotification event) {
    if (_refreshing ||
        event.depth != 0 ||
        event.metrics.axisDirection != AxisDirection.down) {
      return false;
    }
    if (event is OverscrollNotification &&
        event.dragDetails != null &&
        event.overscroll < 0) {
      _move(_pull - event.overscroll);
    } else if (event is ScrollEndNotification) {
      _finish();
    }
    return false;
  }

  void _finish({bool cancel = false}) {
    _vibrated = false;
    if (_pull == 0) return;
    _pull = 0;
    if (!cancel && _height.value >= _threshold) {
      unawaited(_refresh());
    } else {
      _close();
    }
  }

  void _close() {
    _height.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _refresh() async {
    _scale.value = 1;
    setState(() => _refreshing = true);
    _height.animateTo(
      _rest,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
    try {
      // Start the request immediately. Even a cached response gets a
      // visible hold after the list reaches its resting position.
      await Future.wait([
        Future<void>.sync(widget.onRefresh),
        Future<void>.delayed(const Duration(milliseconds: 420)),
      ]);
    } finally {
      if (mounted) {
        await _scale.reverse();
        if (mounted) {
          setState(() => _refreshing = false);
          _close();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerCancel: (_) => _finish(cancel: true),
      child: NotificationListener<ScrollNotification>(
        onNotification: _scroll,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context)
              .copyWith(overscroll: false, physics: _PullPhysics(_retract)),
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _height,
              child: widget.child,
              builder: (context, list) {
                final height = _height.value;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Transform.translate(offset: Offset(0, height), child: list),
                    if (_refreshing || (_pull > 0 && height > _reveal))
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: height,
                        child: Center(
                          child: ScaleTransition(
                            scale: _scale,
                            child: ORLoading(
                              size: 22,
                              value: _refreshing || height >= _threshold
                                  ? null
                                  : (height - _reveal) / (_threshold - _reveal),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PullPhysics extends ClampingScrollPhysics {
  const _PullPhysics(this.retract, {super.parent});
  final double Function(double) retract;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(retract, parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => true;

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (offset < 0 &&
        position.axisDirection == AxisDirection.down &&
        position.extentBefore == 0) {
      return -retract(-offset);
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }
}
