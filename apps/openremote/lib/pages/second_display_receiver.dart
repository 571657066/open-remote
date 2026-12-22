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

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../second_display.dart';
import '../strings.dart';

class SecondDisplayReceiverPage extends StatefulWidget {
  const SecondDisplayReceiverPage(this.display, {super.key});

  final SecondDisplay display;

  @override
  State<SecondDisplayReceiverPage> createState() =>
      _SecondDisplayReceiverPageState();
}

class _SecondDisplayReceiverPageState extends State<SecondDisplayReceiverPage> {
  static const _platform = MethodChannel('openremote/session_window');
  bool _awake = false;

  @override
  void initState() {
    super.initState();
    widget.display.addListener(_syncAwake);
    _syncAwake();
  }

  @override
  void dispose() {
    widget.display.removeListener(_syncAwake);
    if (_awake) unawaited(_keepAwake(false));
    super.dispose();
  }

  void _syncAwake() {
    final keepAwake =
        widget.display.invite != null && widget.display.receiverError == null;
    if (_awake == keepAwake) return;
    _awake = keepAwake;
    unawaited(_keepAwake(keepAwake));
  }

  Future<void> _keepAwake(bool value) async {
    try {
      await _platform.invokeMethod<void>('keepSecondDisplayAwake', value);
    } on MissingPluginException {
      // Older shells do not expose an idle timer override.
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final display = widget.display;
    return ListenableBuilder(
      listenable: display,
      builder: (context, _) {
        final viewer = display.viewer;
        final size = display.videoSize;
        final error = display.receiverError;
        return Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: viewer != null && size != null && display.videoReady
                      ? LayoutBuilder(
                          builder: (context, constraints) {
                            final bounds = secondDisplayBounds(
                              size,
                              constraints.biggest,
                            );
                            if (display.receiverViewOnly) {
                              return InteractiveViewer(
                                panEnabled: false,
                                maxScale: 4,
                                child: Center(
                                  child: SizedBox.fromSize(
                                    size: bounds.size,
                                    child: Texture(textureId: viewer.textureId),
                                  ),
                                ),
                              );
                            }
                            return Stack(
                              children: [
                                Positioned.fromRect(
                                  rect: bounds,
                                  child: SecondDisplayTouchSurface(
                                    viewer: viewer,
                                    size: bounds.size,
                                    videoSize: size,
                                    enabled: display.inputReady,
                                  ),
                                ),
                              ],
                            );
                          },
                        )
                      : error == null
                      ? ORLoadingState(
                          color: Colors.white,
                          textColor: Colors.white,
                          message: s.secondDisplayJoining(
                            display.invite?.name ?? '',
                          ),
                        )
                      : Center(
                          child: Padding(
                            padding: const EdgeInsets.all(ORSpace.lg),
                            child: Text(
                              secondDisplayError(s, error),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                ),
                Positioned(
                  top: ORSpace.sm,
                  right: ORSpace.sm,
                  child: Material(
                    color: Colors.black87,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: s.secondDisplayDisconnect,
                      color: Colors.white,
                      onPressed: display.stopReceiving,
                      icon: const Icon(AppIcons.close),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Uses the same rectangle for the texture and its pointer events.
Rect secondDisplayBounds(Size videoSize, Size viewport) {
  final fitted = applyBoxFit(BoxFit.contain, videoSize, viewport);
  return Alignment.center.inscribe(fitted.destination, Offset.zero & viewport);
}

class SecondDisplayTouchSurface extends StatefulWidget {
  const SecondDisplayTouchSurface({
    super.key,
    required this.viewer,
    required this.size,
    required this.videoSize,
    required this.enabled,
  });

  final ORRemoteViewer viewer;
  final Size size, videoSize;
  final bool enabled;

  @override
  State<SecondDisplayTouchSurface> createState() =>
      _SecondDisplayTouchSurfaceState();
}

class _SecondDisplayTouchSurfaceState extends State<SecondDisplayTouchSurface> {
  final _pointers = <int, Offset>{};
  Offset? _start;
  bool _dragging = false;
  bool _scrolling = false;
  Offset _scrollRemainder = Offset.zero;

  Offset _normalized(Offset local) => Offset(
    (local.dx / widget.size.width).clamp(0.0, 1.0),
    (local.dy / widget.size.height).clamp(0.0, 1.0),
  );

  void _click(Offset local, bool down) {
    final point = _normalized(local);
    widget.viewer.click(point.dx, point.dy, 0, down);
  }

  void _down(PointerDownEvent event) {
    if (_pointers.length >= 2) return;
    final local = event.localPosition;
    _pointers[event.pointer] = local;
    if (_pointers.length == 1) {
      _start = local;
      return;
    }
    if (_dragging) widget.viewer.releaseAll();
    _dragging = false;
    _scrolling = true;
  }

  void _move(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.localPosition;
    if (_scrolling) {
      if (_pointers.length != 2) return;
      final point = _normalized(
        (_pointers.values.first + _pointers.values.last) / 2,
      );
      _scrollRemainder += event.localDelta / 2;
      final dx = _scrollRemainder.dx.round(), dy = _scrollRemainder.dy.round();
      _scrollRemainder -= Offset(dx.toDouble(), dy.toDouble());
      if (dx != 0 || dy != 0) {
        widget.viewer.wheel(
          point.dx,
          point.dy,
          dx.clamp(-1200, 1200),
          dy.clamp(-1200, 1200),
        );
      }
      return;
    }
    final start = _start;
    if (start == null) return;
    if (!_dragging && (start - event.localPosition).distance >= 5) {
      _dragging = true;
      _click(start, true);
    }
    if (_dragging) {
      final point = _normalized(event.localPosition);
      widget.viewer.move(point.dx, point.dy);
    }
  }

  void _up(PointerUpEvent event) {
    if (_pointers.remove(event.pointer) == null || _pointers.isNotEmpty) return;
    if (!_scrolling) {
      if (!_dragging) _click(event.localPosition, true);
      _click(event.localPosition, false);
      _dragging = false;
    }
    _reset();
  }

  void _reset([ORRemoteViewer? previous]) {
    if (_dragging) (previous ?? widget.viewer).releaseAll();
    _pointers.clear();
    _start = null;
    _dragging = _scrolling = false;
    _scrollRemainder = Offset.zero;
  }

  @override
  void didUpdateWidget(SecondDisplayTouchSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.viewer != oldWidget.viewer ||
        widget.size != oldWidget.size ||
        widget.videoSize != oldWidget.videoSize ||
        !widget.enabled) {
      _reset(oldWidget.viewer);
    }
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: widget.enabled ? _down : null,
    onPointerMove: widget.enabled ? _move : null,
    onPointerUp: widget.enabled ? _up : null,
    onPointerCancel: widget.enabled ? (_) => _reset() : null,
    child: Texture(textureId: widget.viewer.textureId),
  );
}
