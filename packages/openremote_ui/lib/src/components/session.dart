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
import 'badges.dart';
import 'display.dart';
import 'pressable.dart';
import 'remote_icon.dart';

/// Faint screen-sharing icon in the corner of accent banners.
class _Watermark extends StatelessWidget {
  const _Watermark({this.size = 150});
  final double size;

  @override
  Widget build(BuildContext context) =>
      Icon(
        AppIcons.screenShare,
        size: size,
        opticalSize: AppIcons.opticalSizeFor(size),
        color: Colors.white.withValues(alpha: 0.1),
      );
}

/// White pill button used on accent banners ("断开所有远控").
class OROnAccentButton extends StatelessWidget {
  const OROnAccentButton({super.key, required this.label, this.onTap});
  final String label;
  final VoidCallback? onTap;

  /// Text colour on the white button. Fixed (not the theme's text colour),
  /// otherwise dark mode would put white text on white.
  static const foreground = Color(0xFF1D1D1F);

  @override
  Widget build(BuildContext context) {
    return ORPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, s) => AnimatedContainer(
        duration: ORMotion.fast,
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.md, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: s.hovered ? 1 : 0.94),
          borderRadius: BorderRadius.circular(ORRadius.sm + 1),
        ),
        child: Text(label, style: context.or.text.label.copyWith(color: foreground, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Accent hero shown while this device is being controlled
/// ("本机被控中 00:00:12 · 当前有 1 台设备正在控制此电脑").
class ORControlledBanner extends StatelessWidget {
  const ORControlledBanner({
    super.key,
    required this.title,
    required this.since,
    required this.subtitle,
    this.action,
    this.onCollapse,
    this.collapseTooltip,
    this.compact = false,
    this.square = false,
  });

  /// Edge-to-edge across the window (the expanded desktop panel).
  final bool square;

  final String title;
  final DateTime since;
  final String subtitle;
  final Widget? action;

  /// Shows the collapse glyph in the top-right corner (window → sidebar card).
  final VoidCallback? onCollapse;
  final String? collapseTooltip;

  /// Slim single-row version pinned on phones.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    const white = Colors.white;
    final deco = BoxDecoration(
      borderRadius: square ? BorderRadius.zero : BorderRadius.circular(ORRadius.lg),
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [c.accent, Color.lerp(c.accent, Colors.white, 0.12)!],
      ),
    );
    if (compact) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: ORSpace.lg, vertical: ORSpace.md),
        decoration: deco,
        child: Row(children: [
          const Icon(AppIcons.screenShare, color: white, size: 20),
          const SizedBox(width: ORSpace.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text('$title ', overflow: TextOverflow.ellipsis, style: t.bodyStrong.copyWith(color: white))),
                ORElapsedText(since: since, style: t.bodyStrong.copyWith(color: white)),
              ]),
              Text(subtitle, style: t.caption.copyWith(color: white.withValues(alpha: 0.85))),
            ]),
          ),
          ?action,
        ]),
      );
    }
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: deco,
      child: Stack(children: [
        const Positioned(right: 70, bottom: -40, child: _Watermark(size: 170)),
        Padding(
          padding: square
              ? const EdgeInsets.fromLTRB(40, 40, 40, 40)
              : const EdgeInsets.fromLTRB(ORSpace.xxl, ORSpace.xxl, ORSpace.xxl, ORSpace.xl),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text('$title ', overflow: TextOverflow.ellipsis, style: t.display.copyWith(color: white, fontSize: 26))),
                  ORElapsedText(since: since, style: t.display.copyWith(color: white, fontSize: 26)),
                ]),
                const SizedBox(height: ORSpace.sm),
                Text(subtitle, style: t.body.copyWith(color: white.withValues(alpha: 0.92), fontSize: 15)),
              ]),
            ),
            ?action,
          ]),
        ),
        if (onCollapse != null)
          Positioned(
            top: ORSpace.sm,
            right: ORSpace.sm,
            child: Tooltip(
              message: collapseTooltip ?? '',
              child: ORPressable(
                onTap: onCollapse,
                builder: (context, s) => Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(AppIcons.closeFullscreen, size: 18, color: white.withValues(alpha: s.hovered ? 1 : 0.85)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Card at the top of the sidebar while controlled; expands to the window.
class ORControlledMiniCard extends StatelessWidget {
  const ORControlledMiniCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    return ORPressable(
      onTap: onTap,
      semanticLabel: title,
      builder: (context, s) => AnimatedContainer(
        duration: ORMotion.fast,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.accent,
          borderRadius: BorderRadius.circular(ORRadius.md + 2),
          border: Border.all(
            color: s.hovered ? Color.lerp(c.accent, Colors.black, 0.22)! : c.accent,
            width: 2,
          ),
        ),
        child: Stack(children: [
          const Positioned(right: -6, bottom: -30, child: _Watermark(size: 90)),
          Padding(
            padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.lg, ORSpace.xl, ORSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.headline.copyWith(color: Colors.white)),
              const SizedBox(height: 4),
              Text(subtitle, style: t.caption.copyWith(color: Colors.white.withValues(alpha: 0.9))),
            ]),
          ),
          const Positioned(
            top: ORSpace.sm,
            right: ORSpace.sm,
            child: Icon(AppIcons.openInFull, size: 16, color: Colors.white),
          ),
        ]),
      ),
    );
  }
}

/// A device currently controlling this one, with a disconnect action.
class ORControllerRow extends StatelessWidget {
  const ORControllerRow({
    super.key,
    required this.name,
    required this.platform,
    required this.mode,
    required this.durationLabel,
    required this.since,
    required this.disconnectLabel,
    this.onDisconnect,
  });

  final String name;
  final ORDevicePlatform platform;
  final String mode;

  /// "连接时长".
  final String durationLabel;
  final DateTime since;
  final String disconnectLabel;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ORSpace.lg, vertical: ORSpace.lg),
      child: Row(children: [
        ORPlatformIcon(platform: platform, size: 40),
        const SizedBox(width: ORSpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: t.body.copyWith(fontSize: 15)),
            const SizedBox(height: 3),
            Row(children: [
              Flexible(child: Text(mode, overflow: TextOverflow.ellipsis, style: t.label)),
              Container(width: 1, height: 11, color: c.border, margin: const EdgeInsets.symmetric(horizontal: ORSpace.sm)),
              Text('$durationLabel ', style: t.label),
              ORElapsedText(since: since, style: t.label),
            ]),
          ]),
        ),
        ORPressable(
          onTap: onDisconnect,
          semanticLabel: disconnectLabel,
          // Both ends opaque, text colour animated too: going from an opaque
          // fill to a translucent one dims mid-way and reads as a flash.
          builder: (context, s) => TweenAnimationBuilder<double>(
            tween: Tween(end: s.hovered ? 1.0 : 0.0),
            duration: ORMotion.fast,
            builder: (context, k, _) => Container(
              padding: const EdgeInsets.symmetric(horizontal: ORSpace.md, vertical: 6),
              decoration: BoxDecoration(
                color: Color.lerp(
                  c.surfaceMuted,
                  Color.alphaBlend(c.danger.withValues(alpha: 0.12), c.surfaceMuted),
                  k,
                ),
                borderRadius: BorderRadius.circular(ORRadius.sm + 1),
                border: Border.all(
                  color: Color.lerp(c.border, c.danger.withValues(alpha: 0.35), k)!,
                ),
              ),
              child: Text(
                disconnectLabel,
                style: t.label.copyWith(color: Color.lerp(c.textPrimary, c.danger, k)),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// "被控中" card on desktop pages while this computer is controlled and the
/// full-window panel is collapsed: accent header (title | message, action,
/// chevron) over the controlling devices, which the chevron folds away.
/// The border turns accent on hover.
class ORControlledStatusCard extends StatefulWidget {
  const ORControlledStatusCard({
    super.key,
    required this.title,
    required this.message,
    required this.sectionTitle,
    required this.children,
    this.action,
    this.initiallyExpanded = true,
  });

  final String title;
  final String message;

  /// "本账号设备".
  final String sectionTitle;
  final List<Widget> children;
  final Widget? action;
  final bool initiallyExpanded;

  @override
  State<ORControlledStatusCard> createState() => _OUControlledStatusCardState();
}

class _OUControlledStatusCardState extends State<ORControlledStatusCard> {
  late bool _expanded = widget.initiallyExpanded;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _hover ? 1.0 : 0.0),
        duration: ORMotion.fast,
        builder: (context, k, child) => Container(
          clipBehavior: Clip.antiAlias,
          // Content clips to the rounded shape; the border is painted on top
          // so nothing inside covers its corners.
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(ORRadius.md),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(ORRadius.md),
            border: Border.all(color: Color.lerp(c.border, c.accent, k)!, width: 1.5),
          ),
          child: child,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: ORSpace.xl, vertical: ORSpace.md + 2),
              color: c.accentSoft,
              child: Row(children: [
                ORRemoteScreenIcon(size: 24, color: c.accent),
                const SizedBox(width: ORSpace.md),
                Text(widget.title, style: t.title.copyWith(color: c.accent, fontSize: 18)),
                Container(
                  width: 1,
                  height: 18,
                  color: c.accent.withValues(alpha: 0.25),
                  margin: const EdgeInsets.symmetric(horizontal: ORSpace.lg),
                ),
                Expanded(child: Text(widget.message, overflow: TextOverflow.ellipsis, style: t.body.copyWith(color: c.accent))),
                if (widget.action != null) ...[const SizedBox(width: ORSpace.md), widget.action!],
                const SizedBox(width: ORSpace.sm),
                AnimatedRotation(
                  duration: ORMotion.normal,
                  turns: _expanded ? 0.5 : 0,
                  child: Icon(AppIcons.chevronDown, color: c.accent),
                ),
              ]),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: ORMotion.normal,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !_expanded
                  ? const SizedBox(width: double.infinity)
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [c.accentSoft.withValues(alpha: 0.5), c.surface],
                        ),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Container(height: 1, color: c.accent.withValues(alpha: 0.15)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.md, ORSpace.lg, 0),
                          child: Text(widget.sectionTitle, style: t.label.copyWith(color: c.textSecondary)),
                        ),
                        ...widget.children,
                      ]),
                    ),
            ),
          ),
        ]),
      ),
    );
  }
}
