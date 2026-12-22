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

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Device wallpaper. Shows the real remote wallpaper when [image] is given;
/// otherwise paints a deterministic abstract placeholder from [seed], so a
/// device always has the same artwork without shipping image assets.
class ORWallpaper extends StatelessWidget {
  const ORWallpaper({super.key, this.image, this.seed = 0, this.expected = false});

  final ImageProvider? image;
  final int seed;
  final bool expected;

  @override
  Widget build(BuildContext context) {
    if (image != null) {
      if (!expected) {
        return Image(image: image!, fit: BoxFit.cover, gaplessPlayback: true);
      }
      return Image(
        image: image!,
        fit: BoxFit.cover,
        frameBuilder: (context, child, frame, synchronous) {
          if (synchronous) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: const Duration(milliseconds: 180),
            child: child,
          );
        },
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      );
    }
    if (expected) return const SizedBox.expand();
    return CustomPaint(painter: _WallpaperPainter(seed), child: const SizedBox.expand());
  }
}

class _WallpaperPainter extends CustomPainter {
  _WallpaperPainter(this.seed);
  final int seed;

  static const _palettes = <List<Color>>[
    [Color(0xFFB9CBE0), Color(0xFF6E9BD8), Color(0xFF1F5FD6), Color(0xFF0E3A9E)],
    [Color(0xFFF3D9C4), Color(0xFFE79A6B), Color(0xFFC2544A), Color(0xFF6B2A4A)],
    [Color(0xFFCFE7DA), Color(0xFF6CB7A0), Color(0xFF237A6B), Color(0xFF0F3F44)],
    [Color(0xFFDCD3F0), Color(0xFF9A86DA), Color(0xFF5B45B8), Color(0xFF2A1F66)],
    [Color(0xFF1E2230), Color(0xFF3C4B78), Color(0xFF6C7FD0), Color(0xFFB7C3F2)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    final p = _palettes[seed.abs() % _palettes.length];
    final rect = Offset.zero & size;
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p[0], Color.lerp(p[0], p[1], 0.5)!],
        ).createShader(rect),
    );
    for (var i = 0; i < 7; i++) {
      final path = Path();
      final baseY = size.height * (0.25 + 0.1 * i + rnd.nextDouble() * 0.1);
      final amp = size.height * (0.12 + rnd.nextDouble() * 0.18);
      final phase = rnd.nextDouble() * math.pi * 2;
      final thickness = size.height * (0.08 + rnd.nextDouble() * 0.12);
      path.moveTo(-20, baseY);
      for (double x = -20; x <= size.width + 20; x += 8) {
        final y = baseY + math.sin(x / size.width * math.pi * 1.6 + phase) * amp;
        path.lineTo(x, y);
      }
      for (double x = size.width + 20; x >= -20; x -= 8) {
        final y = baseY +
            thickness +
            math.sin(x / size.width * math.pi * 1.6 + phase + 0.5) * amp * 0.9;
        path.lineTo(x, y);
      }
      path.close();
      final c1 = p[1 + (i % 3)];
      final c2 = p[1 + ((i + 1) % 3)];
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            colors: [c1.withValues(alpha: 0.85), c2.withValues(alpha: 0.55)],
          ).createShader(rect),
      );
    }
    // Soft vignette so overlaid text stays readable.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0x40000000)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_WallpaperPainter old) => old.seed != seed;
}
