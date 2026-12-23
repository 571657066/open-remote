// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// "远控中" glyph: a screen whose top edge opens into a Wi-Fi signal, on a
/// stand. Marks a device in a remote session (sidebar badge, the controlling
/// banner, the connected cover). Line art in [color] (defaults to the
/// ambient icon colour).
class ORRemoteScreenIcon extends StatelessWidget {
  const ORRemoteScreenIcon({super.key, this.size = 24, this.color});
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    return SizedBox.square(dimension: size, child: CustomPaint(painter: _RemoteScreenPainter(color)));
  }
}

class _RemoteScreenPainter extends CustomPainter {
  _RemoteScreenPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24-unit grid.
    final u = size.width / 24;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35 * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Screen, its top edge open in the middle for the signal.
    const left = 3.0, right = 21.0, top = 9.5, bottom = 19.0, r = 2.6, gapL = 8.6, gapR = 15.4;
    final screen = Path()
      ..moveTo(gapR * u, top * u)
      ..lineTo((right - r) * u, top * u)
      ..arcToPoint(Offset(right * u, (top + r) * u), radius: Radius.circular(r * u))
      ..lineTo(right * u, (bottom - r) * u)
      ..arcToPoint(Offset((right - r) * u, bottom * u), radius: Radius.circular(r * u))
      ..lineTo((left + r) * u, bottom * u)
      ..arcToPoint(Offset(left * u, (bottom - r) * u), radius: Radius.circular(r * u))
      ..lineTo(left * u, (top + r) * u)
      ..arcToPoint(Offset((left + r) * u, top * u), radius: Radius.circular(r * u))
      ..lineTo(gapL * u, top * u);
    canvas.drawPath(screen, stroke);

    // Stand.
    canvas.drawLine(Offset(7.5 * u, 22 * u), Offset(16.5 * u, 22 * u), stroke);

    // Signal: a dot and two arcs opening upwards.
    final centre = Offset(12 * u, 9.6 * u);
    canvas.drawCircle(centre, 1.25 * u, Paint()..color = color);
    for (final radius in [3.6, 6.8]) {
      canvas.drawArc(Rect.fromCircle(center: centre, radius: radius * u), -math.pi * 3 / 4, math.pi / 2, false, stroke);
    }
  }

  @override
  bool shouldRepaint(_RemoteScreenPainter old) => old.color != color;
}
