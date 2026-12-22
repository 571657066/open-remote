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
import 'linux_icon.dart';

/// Device platform, used for icons and grouping.
enum ORDevicePlatform {
  windows(AppIcons.platformWindows, 0.62),
  macos(AppIcons.platformMacos, 0.74),
  linux(null, 0.74),
  android(AppIcons.platformAndroid, 0.72),
  ios(AppIcons.platformIos, 0.68),
  web(AppIcons.platformWeb, 0.66),
  cloud(AppIcons.platformCloud, 0.68);

  const ORDevicePlatform(this.glyph, this.glyphScale);

  /// Null for Linux, whose logo is drawn as a path.
  final IconData? glyph;

  /// Glyph size relative to the tile; evens out each icon's optical size.
  final double glyphScale;

  bool get isMobile => this == android || this == ios;
}

enum ORPresence { online, busy, offline }

/// Rounded-square platform tile. Filled with the accent colour so the whole
/// UI follows the chosen theme colour; offline devices are muted.
class ORPlatformIcon extends StatelessWidget {
  const ORPlatformIcon({
    super.key,
    required this.platform,
    this.size = 24,
    this.muted = false,
  });

  final ORDevicePlatform platform;
  final double size;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final glyphSize = size * platform.glyphScale;
    final foreground = muted ? c.surface : Colors.white;
    final bg = muted ? c.offline.withValues(alpha: 0.35) : c.accent;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: muted
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.lerp(bg, Colors.white, 0.18)!, bg],
              ),
        color: muted ? bg : null,
      ),
      alignment: Alignment.center,
      child: platform == ORDevicePlatform.linux
          ? CustomPaint(
              size: Size.square(glyphSize),
              painter: LinuxIconPainter(foreground),
            )
          : Icon(
              platform.glyph,
              size: glyphSize,
              color: foreground,
            ),
    );
  }
}

/// Small presence dot.
class ORPresenceDot extends StatelessWidget {
  const ORPresenceDot({super.key, required this.presence, this.size = 7});

  final ORPresence presence;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final color = switch (presence) {
      ORPresence.online => c.online,
      ORPresence.busy => c.warning,
      ORPresence.offline => Colors.transparent,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// High-contrast capsule ("● 在线") shown next to a device name.
class ORStatusPill extends StatelessWidget {
  const ORStatusPill({
    super.key,
    required this.label,
    this.presence = ORPresence.online,
    this.dense = false,
  });

  final String label;
  final ORPresence presence;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final offline = presence == ORPresence.offline;
    final small = dense && context.or.metrics.isMobileLayout;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 3 : dense ? ORSpace.sm : ORSpace.md - 2,
        vertical: small ? 1 : dense ? 2 : ORSpace.xs + 1,
      ),
      decoration: BoxDecoration(
        color: offline ? c.surfaceMuted : c.pillBackground,
        borderRadius: BorderRadius.circular(ORRadius.pill),
        border: offline ? Border.all(color: c.border) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: small ? 5 : 7,
            height: small ? 5 : 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: switch (presence) {
                ORPresence.online => c.online,
                ORPresence.busy => c.warning,
                ORPresence.offline => c.offline,
              },
            ),
          ),
          SizedBox(width: small ? 3 : ORSpace.xs + 2),
          Text(
            label,
            style: (small ? t.caption.copyWith(fontSize: 9, height: 12 / 9) : dense ? t.caption : t.label).copyWith(
              color: offline ? c.textSecondary : c.pillForeground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Small rounded tag, e.g. "本机" or "UDP".
class ORTag extends StatelessWidget {
  const ORTag({super.key, required this.label, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: accent ? c.accentSoft : c.surfaceMuted,
        borderRadius: BorderRadius.circular(ORRadius.sm - 2),
      ),
      child: Text(
        label,
        style: context.or.text.caption.copyWith(
          color: accent ? c.accent : c.textSecondary,
          fontWeight: FontWeight.w600,
          fontSize: 11,
        ),
      ),
    );
  }
}

/// High-contrast feedback over arbitrary content.
class ORAccentPill extends StatelessWidget {
  const ORAccentPill({super.key, required this.label, this.icon});
  final String label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Material(
      color: c.accent,
      borderRadius: BorderRadius.circular(ORRadius.pill),
      elevation: icon == null ? 0 : 6,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: ORSpace.md,
          vertical: 6,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: c.onAccent),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.or.text.label.copyWith(color: c.onAccent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
