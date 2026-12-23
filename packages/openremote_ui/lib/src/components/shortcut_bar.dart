// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:material_ui/material_ui.dart';

import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'pressable.dart';

/// A horizontally scrollable key strip with fixed actions beside the keys.
/// Its parent positions the strip above the keyboard's safe area.
class ORShortcutBar extends StatefulWidget {
  const ORShortcutBar({super.key, required this.keys, required this.actions});

  final List<Widget> keys, actions;

  static const fadeWidth = ORSpace.lg;

  @override
  State<ORShortcutBar> createState() => _ORShortcutBarState();
}

class _ORShortcutBarState extends State<ORShortcutBar> {
  bool _left = false, _right = false;

  void _updateEdges(ScrollMetrics metrics) {
    final before = metrics.extentBefore > 0;
    final after = metrics.extentAfter > 0;
    final (left, right) = metrics.axisDirection == AxisDirection.left
        ? (after, before)
        : (before, after);
    if (left == _left && right == _right) return;
    setState(() {
      _left = left;
      _right = right;
    });
  }

  @override
  Widget build(BuildContext context) => ORShortcutSurface(
    child: Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(ORRadius.xl),
            // Layout changes (rotation or customized keys) can change the
            // scroll range without changing the current scroll offset.
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (event) {
                if (event.depth == 0) _updateEdges(event.metrics);
                return false;
              },
              child: NotificationListener<ScrollNotification>(
                onNotification: (event) {
                  if (event.depth == 0) _updateEdges(event.metrics);
                  return false;
                },
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) {
                    final edge = bounds.width > 0
                        ? (ORShortcutBar.fadeWidth / bounds.width).clamp(
                            0.0,
                            .5,
                          )
                        : 0.0;
                    return LinearGradient(
                      colors: [
                        _left ? Colors.transparent : Colors.white,
                        Colors.white,
                        Colors.white,
                        _right ? Colors.transparent : Colors.white,
                      ],
                      stops: [0, edge, 1 - edge, 1],
                    ).createShader(bounds);
                  },
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: widget.keys),
                  ),
                ),
              ),
            ),
          ),
        ),
        ...widget.actions,
      ],
    ),
  );
}

/// Matching surfaces for the shortcut strip and its expanded editor.
class ORShortcutSurface extends StatelessWidget {
  const ORShortcutSurface({
    super.key,
    required this.child,
    this.expanded = false,
  });

  final Widget child;
  final bool expanded;

  @override
  Widget build(BuildContext context) => Material(
    color: context.or.colors.surfaceMuted,
    shape: expanded
        ? RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ORRadius.xl),
          )
        : const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    elevation: 4,
    shadowColor: context.or.colors.brightness == Brightness.dark
        ? Colors.black38
        : Colors.black12,
    child: Padding(padding: const EdgeInsets.all(ORSpace.sm), child: child),
  );
}

Color _keyFill(BuildContext context, ORInteraction state) {
  final c = context.or.colors;
  final fill = Color.alphaBlend(c.pressed, c.surfaceRaised);
  return state.pressed ? Color.alphaBlend(c.pressed, fill) : fill;
}

class ORShortcutAction extends StatelessWidget {
  const ORShortcutAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.onLongPress,
    this.size = 36,
    this.primary = false,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed, onLongPress;
  final double size;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final highlighted = primary && onPressed != null;
    return Tooltip(
      message: tooltip,
      triggerMode: onLongPress == null
          ? TooltipTriggerMode.longPress
          : TooltipTriggerMode.manual,
      child: ORPressable(
        semanticLabel: tooltip,
        onTap: onPressed,
        onLongPress: onLongPress,
        builder: (context, state) => Container(
          width: size,
          height: 36,
          padding: const EdgeInsets.all(2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: highlighted ? c.accent : _keyFill(context, state),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 19,
              color: !state.enabled
                  ? c.textTertiary
                  : highlighted
                  ? c.onAccent
                  : c.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class ORShortcutKey extends StatelessWidget {
  const ORShortcutKey({
    super.key,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.width,
    this.icon,
    this.selected = false,
  });

  final String label;
  final String? tooltip;
  final double? width;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Semantics(
      selected: selected,
      child: ORPressable(
        semanticLabel: tooltip ?? label,
        onTap: onTap,
        builder: (context, state) => Container(
          width: width,
          height: 36,
          constraints: BoxConstraints(minWidth: width ?? 36),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? c.accent : _keyFill(context, state),
              borderRadius: BorderRadius.circular(ORRadius.md),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: width == null ? 6 : 2),
              child: Center(
                widthFactor: 1,
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: icon == null
                        ? Text(
                            label,
                            style: context.or.text.label.copyWith(
                              color: selected ? c.onAccent : c.textPrimary,
                            ),
                          )
                        : Icon(
                            icon,
                            size: 18,
                            color: selected ? c.onAccent : c.textPrimary,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
