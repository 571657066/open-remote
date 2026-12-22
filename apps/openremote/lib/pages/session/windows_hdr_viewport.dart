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

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:openremote_native/openremote_native.dart';

/// Keeps Windows' native picture window, which shows SDR and HDR, inside the
/// video and leaves Flutter's menus and overlays visible. This only measures
/// frames Flutter draws.
class WindowsHdrViewport extends StatefulWidget {
  const WindowsHdrViewport({
    super.key,
    this.viewer,
    this.onVisibility,
    required this.visible,
    required this.exclusions,
    required this.child,
  }) : assert((viewer == null) != (onVisibility == null));

  final ORRemoteViewer? viewer;
  final ValueChanged<bool>? onVisibility;
  final bool visible;
  final List<GlobalKey> exclusions;
  final Widget child;

  @override
  State<WindowsHdrViewport> createState() => _WindowsHdrViewportState();
}

class _WindowsHdrViewportState extends State<WindowsHdrViewport> {
  Rect? _bounds;
  List<Rect> _exclusions = const [];
  var _routeVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  @override
  void didUpdateWidget(WindowsHdrViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewer != widget.viewer) {
      unawaited(oldWidget.viewer?.setWindowsHdrViewport(null));
      _bounds = null;
      _exclusions = const [];
    }
  }

  Rect? _pixels(RenderObject? render, double scale) {
    if (render is! RenderBox ||
        !render.attached ||
        !render.hasSize ||
        render.size.isEmpty) {
      return null;
    }
    final area = render.localToGlobal(Offset.zero) & render.size;
    return area.isFinite
        ? Rect.fromLTRB(
            (area.left * scale).floorToDouble(),
            (area.top * scale).floorToDouble(),
            (area.right * scale).ceilToDouble(),
            (area.bottom * scale).ceilToDouble(),
          )
        : null;
  }

  /// What toasts and tooltips paint above this page: they sit in the overlay,
  /// not in the page, and have no key here.
  List<RenderBox> _floating() {
    final own = context.findRenderObject();
    if (own == null) return const [];
    final boxes = <RenderBox>[];
    void painted(RenderObject node) {
      switch (node) {
        case RenderOffstage(offstage: true):
          return;
        case RenderDecoratedBox() ||
            RenderPhysicalModel() ||
            RenderPhysicalShape() ||
            RenderBackdropFilter() ||
            RenderCustomPaint() ||
            RenderParagraph():
          boxes.add(node as RenderBox);
        default:
          node.visitChildren(painted);
      }
    }

    for (final overlay in {
      Overlay.maybeOf(context),
      Overlay.maybeOf(context, rootOverlay: true),
    }) {
      final theater = overlay?.context.findRenderObject();
      if (theater == null) continue;
      // The entry this page is in; the ones after it lie above.
      RenderObject? page = own;
      while (page != null && page.parent != theater) {
        page = page.parent;
      }
      if (page == null) continue;
      var above = false;
      theater.visitChildren((child) {
        if (child == page) {
          above = true;
        } else if (above) {
          painted(child);
        }
      });
    }
    return boxes;
  }

  void _measure(Duration _) {
    if (!mounted) return;
    final scale = View.of(context).devicePixelRatio;
    final bounds = widget.visible && _routeVisible
        ? _pixels(context.findRenderObject(), scale)
        : null;
    final exclusions = [
      if (bounds != null)
        for (final render in [
          for (final key in widget.exclusions)
            key.currentContext?.findRenderObject(),
          ..._floating(),
        ])
          if (_pixels(render, scale) case final box? when box.overlaps(bounds))
            box.intersect(bounds),
    ];
    if (bounds != _bounds || !listEquals(exclusions, _exclusions)) {
      _bounds = bounds;
      _exclusions = exclusions;
      widget.onVisibility?.call(bounds != null && exclusions.isEmpty);
      unawaited(widget.viewer?.setWindowsHdrViewport(bounds, exclusions));
    }
    WidgetsBinding.instance.addPostFrameCallback(_measure);
  }

  @override
  Widget build(BuildContext context) {
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    return widget.child;
  }

  @override
  void dispose() {
    unawaited(widget.viewer?.setWindowsHdrViewport(null));
    super.dispose();
  }
}
