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

import 'package:material_ui/material_ui.dart';

import '../foundation/platform_profile.dart';
import '../foundation/icons.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'pressable.dart';
import 'surfaces.dart';

/// Pieces used when a phone or tablet controls a computer: the remote
/// pointer, the bottom dock, and the big action tiles in the operations sheet.
/// The floating virtual controls live in `virtual_controls.dart`. All text
/// comes in as parameters.

/// Frosted chrome over the remote picture, with the border painted outside the
/// content's layout so it does not change the controls' dimensions.
class ORSessionGlass extends StatelessWidget {
  const ORSessionGlass({
    super.key,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.tintOpacity,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double? tintOpacity;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: ORGlass(
            effect: ORMaterialEffect.blur,
            borderRadius: borderRadius,
            tintOpacity: tintOpacity,
            child: const SizedBox.expand(),
          ),
        ),
      ),
      child,
    ],
  );
}

/// Classic arrow pointer drawn over the remote screen.
class ORRemoteCursor extends StatelessWidget {
  const ORRemoteCursor({super.key, this.size = 22});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size * 0.72, size), painter: _CursorPainter());
}

class _CursorPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, h * 0.78)
      ..lineTo(w * 0.27, h * 0.58)
      ..lineTo(w * 0.47, h)
      ..lineTo(w * 0.64, h * 0.92)
      ..lineTo(w * 0.45, h * 0.54)
      ..lineTo(w, h * 0.54)
      ..close();
    canvas.drawShadow(path, Colors.black, 2, false);
    canvas.drawPath(path, Paint()..color = Colors.white);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, w / 14)
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// One entry of [ORSessionDock].
class ORDockItem {
  const ORDockItem({
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
}

/// Solid or translucent dark bar pinned under the remote screen on phones.
/// Horizontal in portrait; pass [axis] vertical for a side rail in landscape.
class ORSessionDock extends StatelessWidget {
  const ORSessionDock({
    super.key,
    required this.items,
    this.axis = Axis.horizontal,
    this.backgroundColor,
  });
  /// Height of the horizontal bar, without the bottom safe area.
  static const double barHeight = 68;

  final List<ORDockItem> items;
  final Axis axis;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    // A phone in landscape is wider than 600 too; only the short side tells them apart.
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    final controls = axis == Axis.vertical
        ? LayoutBuilder(
            builder: (context, constraints) {
              final side = constraints.hasBoundedHeight && items.isNotEmpty
                  ? constraints.maxHeight / items.length
                  : 68.0;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, item) in items.indexed)
                    SizedBox.square(
                      dimension: side,
                      child: _LandscapeDockCell(item: item, divider: index < items.length - 1),
                    ),
                ],
              );
            },
          )
        : SafeArea(
            top: false,
            left: false,
            child: SizedBox(
              height: barHeight,
              child: Center(
                child: SizedBox(
                  width: tablet ? 520 : double.infinity,
                  child: Row(
                    children: [
                      for (final item in items)
                        Expanded(
                          child: ORPressable(
                            onTap: item.onTap,
                            semanticLabel: item.label,
                            builder: (context, state) => AnimatedOpacity(
                              duration: ORMotion.fast,
                              opacity: !state.enabled
                                  ? OROpacity.disabled
                                  : state.pressed
                                  ? 0.55
                                  : 1,
                              child: _dockItemContent(context, item, vertical: false),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
    if (backgroundColor case final color?) {
      return ColoredBox(color: color, child: controls);
    }
    return ORSessionGlass(
      borderRadius: axis == Axis.vertical && tablet
          ? BorderRadius.circular(28)
          : BorderRadius.zero,
      child: controls,
    );
  }
}

Widget _dockItemContent(
  BuildContext context,
  ORDockItem item, {
  required bool vertical,
}) {
  final accent = context.or.colors.accent;
  return Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(
        item.icon,
        size: vertical ? 22 : 26,
        opticalSize: AppIcons.opticalSizeFor(vertical ? 22 : 26),
        fill: AppIcons.defaultFill,
        weight: AppIcons.defaultWeight,
        color: item.active ? accent : Colors.white,
      ),
      const SizedBox(height: 4),
      Text(
        item.label,
        textAlign: TextAlign.center,
        maxLines: 2,
        style: context.or.text.caption.copyWith(
          color: item.active ? accent : Colors.white.withValues(alpha: 0.9),
          fontSize: vertical ? 10 : 12,
          height: 1.15,
        ),
      ),
    ],
  );
}

class _LandscapeDockCell extends StatefulWidget {
  const _LandscapeDockCell({required this.item, required this.divider});

  final ORDockItem item;
  final bool divider;

  @override
  State<_LandscapeDockCell> createState() => _LandscapeDockCellState();
}

class _LandscapeDockCellState extends State<_LandscapeDockCell> {
  static const _tapFeedbackDuration = Duration(milliseconds: 110);
  static const _pressedColor = Color(0x33FFFFFF);

  Timer? _tapFeedback;

  void _activate() {
    _tapFeedback?.cancel();
    // A quick tap can finish before a frame paints the pointer-down state.
    setState(() {
      _tapFeedback = Timer(_tapFeedbackDuration, () {
        setState(() => _tapFeedback = null);
      });
    });
    widget.item.onTap?.call();
  }

  @override
  void dispose() {
    _tapFeedback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ORPressable(
      onTap: widget.item.onTap == null ? null : _activate,
      semanticLabel: widget.item.label,
      builder: (context, state) {
        final highlighted =
            state.enabled && (state.pressed || _tapFeedback != null);
        final restingColor = state.hovered || state.focused
            ? context.or.colors.hover
            : Colors.transparent;
        return AnimatedContainer(
          duration: highlighted ? Duration.zero : ORMotion.fast,
          color: highlighted ? _pressedColor : restingColor,
          foregroundDecoration: widget.divider
              ? const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Color(0x1FFFFFFF), width: 0.6),
                  ),
                )
              : null,
          child: AnimatedOpacity(
            duration: ORMotion.fast,
            opacity: state.enabled ? 1 : OROpacity.disabled,
            child: _dockItemContent(context, widget.item, vertical: true),
          ),
        );
      },
    );
  }
}

/// Large square tile in the session operations sheet ("退出远控", "声音" …).
/// [active] fills it with the accent colour.
class ORActionTile extends StatelessWidget {
  const ORActionTile({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
    this.onTap,
    this.size = 92,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ORPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, st) => AnimatedOpacity(
        duration: ORMotion.fast,
        opacity: st.enabled ? 1 : OROpacity.disabled,
        child: AnimatedContainer(
          duration: ORMotion.fast,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: active
                ? (st.pressed
                      ? Color.lerp(c.accent, Colors.black, 0.15)
                      : c.accent)
                : Colors.white.withValues(alpha: st.pressed ? 0.18 : 0.11),
            borderRadius: BorderRadius.circular(ORRadius.lg + 2),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: size < 80 ? 22 : 28,
                opticalSize: AppIcons.opticalSizeFor(size < 80 ? 22 : 28),
                fill: AppIcons.defaultFill,
                weight: AppIcons.defaultWeight,
                color: Colors.white,
              ),
              SizedBox(height: size < 80 ? ORSpace.xs : ORSpace.sm),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.or.text.label.copyWith(color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
