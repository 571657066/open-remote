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
