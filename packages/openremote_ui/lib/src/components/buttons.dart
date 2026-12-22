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

import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'pressable.dart';

enum ORButtonVariant { primary, secondary, ghost, danger, dangerPrimary }

enum ORButtonSize { small, medium, large }

/// Text button with optional leading icon.
class ORButton extends StatelessWidget {
  const ORButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.variant = ORButtonVariant.primary,
    this.size = ORButtonSize.medium,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final ORButtonVariant variant;
  final ORButtonSize size;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final phoneAction = context.or.metrics.isMobileLayout && size == ORButtonSize.large;
    final (height, hPad, fontSize) = switch (size) {
      ORButtonSize.small => (30.0, ORSpace.md, 13.0),
      ORButtonSize.medium => (38.0, ORSpace.lg, 14.0),
      ORButtonSize.large => (48.0, ORSpace.xl, 16.0),
    };
    final (bg, fg, border) = switch (variant) {
      ORButtonVariant.primary => (c.accent, c.onAccent, null),
      ORButtonVariant.secondary => (c.surface, c.textPrimary, c.border),
      ORButtonVariant.ghost => (Colors.transparent, c.accent, null),
      ORButtonVariant.dangerPrimary => (c.danger, c.onAccent, null),
      ORButtonVariant.danger => (c.danger.withValues(alpha: 0.1), c.danger, null),
    };
    return ORPressable(
      onTap: onPressed,
      semanticLabel: label,
      builder: (context, s) {
        final hoverColor = variant == ORButtonVariant.primary
            ? Colors.white.withValues(alpha: 0.12)
            : c.hover;
        final pressColor = variant == ORButtonVariant.primary
            ? Colors.black.withValues(alpha: 0.14)
            : c.pressed;
        final target = !s.enabled
            ? 0.0
            : s.pressed
                ? 1.0
                : s.hovered
                    ? 0.5
                    : 0.0;
        return AnimatedOpacity(
          duration: ORMotion.fast,
          opacity: s.enabled ? 1 : OROpacity.disabled,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: target),
            duration: ORMotion.fast,
            builder: (context, k, child) {
              final overlay = k <= 0.5
                  ? Color.lerp(Colors.transparent, hoverColor, k * 2)!
                  : Color.lerp(hoverColor, pressColor, (k - 0.5) * 2)!;
              return Container(
                width: expand ? double.infinity : null,
                height: height,
                padding: EdgeInsets.symmetric(horizontal: hPad),
                decoration: BoxDecoration(
                  color: overlay.a == 0 ? bg : Color.alphaBlend(overlay, bg),
                  borderRadius: BorderRadius.circular(phoneAction ? ORRadius.md : ORRadius.pill),
                  border: border == null ? null : Border.all(color: border),
                  boxShadow: s.focused
                      ? [BoxShadow(color: c.accent.withValues(alpha: 0.35), spreadRadius: 3)]
                      : null,
                ),
                child: child,
              );
            },
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: fontSize + 3, color: fg),
                    const SizedBox(width: ORSpace.xs + 2),
                  ],
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: (phoneAction ? t.body : t.bodyStrong).copyWith(color: fg, fontSize: fontSize),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Square icon-only button used in toolbars.
class ORIconButton extends StatelessWidget {
  const ORIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.size = 34,
    this.selected = false,
    this.filled = false,
    this.color,
    this.iconSize,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  /// Glyph size; defaults to a fraction of [size].
  final double? iconSize;
  final bool selected;

  /// Whether the icon renders in its filled style (defaults to `false`;
  /// selected toolbar buttons differentiate by colour only).
  final bool filled;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ORTooltip(
      message: tooltip,
      child: ORPressable(
        onTap: onPressed,
        semanticLabel: tooltip,
        selected: selected,
        builder: (context, s) => AnimatedOpacity(
          duration: ORMotion.fast,
          opacity: s.enabled ? 1 : OROpacity.disabled,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: selected ? 2.0 : s.pressed ? 1.0 : s.hovered ? 0.5 : 0.0),
            duration: ORMotion.fast,
            builder: (context, k, child) {
              final Color bg;
              if (k > 1.0) {
                bg = Color.lerp(c.pressed, c.accentSoft, k - 1.0)!;
              } else if (k > 0.5) {
                bg = Color.lerp(c.hover, c.pressed, (k - 0.5) * 2)!;
              } else {
                bg = Color.lerp(Colors.transparent, c.hover, k * 2)!;
              }
              return Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(ORRadius.md),
                ),
                child: child,
              );
            },
            child: Icon(
              icon,
              size: iconSize ?? size * 0.56,
              fill: filled ? AppIcons.activeFill : AppIcons.defaultFill,
              weight: AppIcons.defaultWeight,
              color: color ?? (selected ? c.accent : c.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

class ORTooltip extends StatelessWidget {
  const ORTooltip({super.key, required this.message, required this.child});
  final String message;
  final Widget child;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: message,
    waitDuration: const Duration(milliseconds: 500),
    child: child,
  );
}

/// Full-row or inline action with keyboard, hover and press feedback.
class ORActionSurface extends StatelessWidget {
  const ORActionSurface({
    super.key,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.selected = false,
    this.radius = 0,
  });
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget child;
  final bool selected;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ORPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      builder: (context, state) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          color: state.pressed
              ? c.pressed
              : state.hovered || state.focused
              ? c.hover
              : selected
              ? c.accentSoft
              : null,
        ),
        child: child,
      ),
    );
  }
}

class ORChip extends StatelessWidget {
  const ORChip({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.trailing,
    this.dense = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final IconData? trailing;
  final bool dense;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    return ORPressable(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      builder: (context, state) => AnimatedContainer(
        duration: ORMotion.fast,
        padding: EdgeInsets.symmetric(
          horizontal: dense ? ORSpace.md - 2 : ORSpace.md,
        ),
        decoration: BoxDecoration(
          color: state.pressed
              ? c.pressed
              : selected
              ? c.accentSoft
              : state.hovered || state.focused
              ? c.hover
              : dense
              ? c.surfaceMuted
              : c.surface,
          borderRadius: BorderRadius.circular(ORRadius.pill),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.4) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: (dense ? t.caption : t.label).copyWith(
                color: selected ? c.accent : c.textPrimary,
                fontWeight: selected ? FontWeight.w600 : null,
              ),
            ),
            if (trailing != null)
              Icon(
                trailing,
                size: 15,
                color: selected ? c.accent : c.textSecondary,
              ),
          ],
        ),
      ),
    );
  }
}

/// Icon above a label, for a toolbar or an emphasized action rail.
/// A muted rail action can remain tappable to explain missing prerequisites.
class ORStackedButton extends StatelessWidget {
  const ORStackedButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.emphasized,
    this.tooltip,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;
  final bool? emphasized;
  final String? tooltip;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final rail = emphasized != null;
    final active = emphasized == true;
    final mutedRail = rail && !active;
    final foreground = active
        ? c.onAccent
        : rail
        ? c.textTertiary
        : danger
        ? c.danger
        : c.textPrimary;
    Widget content(Color background, {double opacity = 1}) => Opacity(
      opacity: opacity,
      child: AnimatedContainer(
        duration: ORMotion.fast,
        width: rail ? 76 : null,
        padding: EdgeInsets.symmetric(
          vertical: rail ? ORSpace.sm + 2 : ORSpace.sm,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(ORRadius.md),
          border: mutedRail ? Border.all(color: c.border) : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: rail ? 20 : null, color: foreground),
            SizedBox(height: rail ? 3 : 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.or.text.caption.copyWith(
                color: foreground,
                fontWeight: active ? FontWeight.w600 : null,
              ),
            ),
          ],
        ),
      ),
    );
    if (mutedRail) {
      return Semantics(
        button: true,
        enabled: false,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: content(c.surfaceMuted),
        ),
      );
    }
    final button = ORPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, state) {
        final highlight = state.hovered || state.focused;
        final background = active
            ? Color.alphaBlend(
                state.pressed
                    ? Colors.black.withValues(alpha: 0.14)
                    : highlight
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.transparent,
                c.accent,
              )
            : state.pressed
            ? c.pressed
            : highlight
            ? c.hover
            : c.hover.withValues(alpha: 0);
        return content(background, opacity: state.enabled ? 1 : OROpacity.disabled);
      },
    );
    if (tooltip == null) return button;
    return ORTooltip(message: tooltip!, child: button);
  }
}

class ORFloatingAction extends StatelessWidget {
  const ORFloatingAction({
    super.key,
    required this.onTap,
    required this.child,
    this.primary = false,
  });
  final VoidCallback? onTap;
  final Widget child;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final radius = primary ? ORRadius.pill : ORRadius.lg;
    return Material(
      color: primary ? c.accent : c.surfaceRaised,
      elevation: primary ? 4 : 3,
      shadowColor: Colors.black.withValues(alpha: primary ? 0.3 : 0.25),
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: child,
      ),
    );
  }
}
