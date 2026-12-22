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
import 'package:openremote_ui/openremote_ui.dart';

/// Full-screen control-centre button: dragged anywhere, it snaps to the
/// nearest edge on release and tucks most of itself away there until the
/// pointer comes near.
class SessionFloatingBall extends StatefulWidget {
  const SessionFloatingBall({
    super.key,
    required this.area,
    required this.position,
    required this.onMoved,
    required this.onTap,
    required this.label,
    this.active = false,
  });

  static const size = 44.0;

  /// The space it moves in.
  final Size area;

  /// Its top-left; snapped against an edge after each drag.
  final Offset position;
  final ValueChanged<Offset> onMoved;
  final VoidCallback onTap;
  final String label;

  /// The menu it opens is showing: stay fully out.
  final bool active;

  @override
  State<SessionFloatingBall> createState() => _SessionFloatingBallState();
}

enum _Edge { left, right, top, bottom }

class _SessionFloatingBallState extends State<SessionFloatingBall> {
  static const _size = SessionFloatingBall.size;

  /// How much of it stays visible when tucked into an edge.
  static const _peek = 14.0;
  bool _hovered = false;
  bool _dragging = false;
  Offset? _drag;

  Offset _clamp(Offset p) => Offset(
        p.dx.clamp(0, (widget.area.width - _size).clamp(0, double.infinity)),
        p.dy.clamp(0, (widget.area.height - _size).clamp(0, double.infinity)),
      );

  _Edge _edgeOf(Offset p) {
    final distances = {
      _Edge.left: p.dx,
      _Edge.right: widget.area.width - _size - p.dx,
      _Edge.top: p.dy,
      _Edge.bottom: widget.area.height - _size - p.dy,
    };
    return distances.entries.reduce((a, b) => a.value <= b.value ? a : b).key;
  }

  Offset _snap(Offset p) {
    final c = _clamp(p);
    return switch (_edgeOf(c)) {
      _Edge.left => Offset(0, c.dy),
      _Edge.right => Offset(widget.area.width - _size, c.dy),
      _Edge.top => Offset(c.dx, 0),
      _Edge.bottom => Offset(c.dx, widget.area.height - _size),
    };
  }

  @override
  Widget build(BuildContext context) {
    final resting = _snap(widget.position);
    var shown = _dragging ? _drag ?? resting : resting;
    if (!_dragging && !_hovered && !widget.active) {
      // Tuck it into its edge.
      const hide = _size - _peek;
      shown += switch (_edgeOf(resting)) {
        _Edge.left => const Offset(-hide, 0),
        _Edge.right => const Offset(hide, 0),
        _Edge.top => const Offset(0, -hide),
        _Edge.bottom => const Offset(0, hide),
      };
    }
    return AnimatedPositioned(
      duration: _dragging ? Duration.zero : ORMotion.normal,
      curve: Curves.easeOutCubic,
      left: shown.dx,
      top: shown.dy,
      width: _size,
      height: _size,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: Semantics(
          button: true,
          label: widget.label,
          child: GestureDetector(
            onTap: widget.onTap,
            onPanStart: (_) => setState(() {
              _dragging = true;
              _drag = resting;
            }),
            onPanUpdate: (d) => setState(() => _drag = _clamp((_drag ?? resting) + d.delta)),
            onPanEnd: (_) {
              final end = _snap(_drag ?? resting);
              setState(() {
                _dragging = false;
                _drag = null;
              });
              widget.onMoved(end);
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFE6E6E8), Color(0xFFC4C4C8)],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF8E8E93), width: 1.5),
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 3))],
              ),
              child: Padding(
                padding: const EdgeInsets.all(2.5),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: const Color(0xCCFFFFFF), width: 1),
                  ),
                  child: const Center(child: _ControlGlyph()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two stacked switches, the control-centre mark.
class _ControlGlyph extends StatelessWidget {
  const _ControlGlyph();

  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size(22, 20), painter: _ControlGlyphPainter());
}

class _ControlGlyphPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = const Color(0xFF1C1C1E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final fill = Paint()..color = const Color(0xFF1C1C1E);
    final h = (size.height - 4) / 2;
    for (final (i, dotLeft) in [(0, true), (1, false)]) {
      final r = Rect.fromLTWH(1, 1 + i * (h + 2), size.width - 2, h - 2);
      canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.height / 2)), stroke);
      final cx = dotLeft ? r.left + r.height / 2 : r.right - r.height / 2;
      canvas.drawCircle(Offset(cx, r.center.dy), r.height / 2 - 2.2, fill);
    }
  }

  @override
  bool shouldRepaint(_ControlGlyphPainter old) => false;
}
