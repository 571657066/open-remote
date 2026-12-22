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

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';

/// Virtual controls that float over the remote picture on a phone or tablet.
///
/// They share one look: a dark translucent face with a faint rim, white text
/// or a small mouse picture, and the accent color while pressed. They report
/// raw pointer down and up, so several can be held at once. Pass
/// `enabled: false` to draw a control without reacting to touch (the layout
/// editor does this).

const _ink = Color(0xF7FFFFFF);
const _faint = Color(0x99FFFFFF);
const _rim = Color(0x26FFFFFF);
const _face = Color(0x9E26272C);

/// Dark translucent surface in the given shape.
class ORPadGlass extends StatelessWidget {
  const ORPadGlass({
    super.key,
    required this.borderRadius,
    required this.child,
    this.width,
    this.height,
    this.tint,
    this.rim = _rim,
  });

  final BorderRadius borderRadius;
  final double? width, height;

  /// Replaces the dark face, for pressed and latched states.
  final Color? tint;
  final Color rim;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: ORMotion.fast,
    width: width,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: borderRadius,
      color: tint ?? _face,
      border: Border.all(color: rim),
    ),
    child: child,
  );
}

/// Which part of [ORPadMouseGlyph] is lit.
enum ORPadMousePart { left, right, wheel }

/// Flat grey disc behind the mouse controls.
const _disc = Color(0x8C3A3A3C);

/// Mouse glyph with the selected button or wheel highlighted.
class ORPadMouseGlyph extends StatelessWidget {
  const ORPadMouseGlyph({super.key, required this.part, required this.size});
  final ORPadMousePart part;

  /// Height; the mouse is 0.8 as wide.
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(size * 0.8, size),
    painter: _MouseGlyphPainter(part, context.or.colors.accent),
  );
}

class _MouseGlyphPainter extends CustomPainter {
  _MouseGlyphPainter(this.part, this.accent);
  final ORPadMousePart part;
  final Color accent;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final stroke = math.max(1.5, w * 0.075);
    final i = stroke / 2;
    final bw = w - stroke, bh = h - stroke;
    Offset p(double x, double y) => Offset(i + x * bw, i + y * bh);
    Offset q(double x, double y) => Offset(i + (1 - x) * bw, i + y * bh);
    final r1 = p(0.9, 0.3), r2 = p(0.9, 0.52), r3 = p(1, 0.74);
    final body = Path()
      ..moveTo(p(0.5, 0).dx, p(0.5, 0).dy)
      ..cubicTo(
        p(0.76, 0).dx,
        p(0.76, 0).dy,
        r1.dx,
        p(0, 0.08).dy,
        r1.dx,
        r1.dy,
      )
      ..cubicTo(
        r1.dx,
        p(0, 0.42).dy,
        p(0.87, 0).dx,
        p(0, 0.46).dy,
        r2.dx,
        r2.dy,
      )
      ..cubicTo(p(0.97, 0).dx, p(0, 0.6).dy, r3.dx, p(0, 0.64).dy, r3.dx, r3.dy)
      ..cubicTo(
        r3.dx,
        p(0, 0.92).dy,
        p(0.76, 1).dx,
        p(0, 1).dy,
        p(0.5, 1).dx,
        p(0.5, 1).dy,
      )
      ..cubicTo(
        q(0.76, 1).dx,
        q(0, 1).dy,
        q(1, 0).dx,
        q(0, 0.92).dy,
        q(1, 0.74).dx,
        q(1, 0.74).dy,
      )
      ..cubicTo(
        q(1, 0).dx,
        q(0, 0.64).dy,
        q(0.97, 0).dx,
        q(0, 0.6).dy,
        q(0.9, 0.52).dx,
        q(0.9, 0.52).dy,
      )
      ..cubicTo(
        q(0.87, 0).dx,
        q(0, 0.46).dy,
        q(0.9, 0).dx,
        q(0, 0.42).dy,
        q(0.9, 0.3).dx,
        q(0.9, 0.3).dy,
      )
      ..cubicTo(
        q(0.9, 0).dx,
        q(0, 0.08).dy,
        q(0.76, 0).dx,
        q(0, 0).dy,
        p(0.5, 0).dx,
        p(0.5, 0).dy,
      )
      ..close();
    canvas.drawPath(body, Paint()..color = const Color(0xFFB9B9BC));
    canvas.save();
    canvas.clipPath(body);
    final lit = Paint()..color = accent;
    final pad = stroke * 0.9;
    final split = h * 0.34;
    switch (part) {
      case ORPadMousePart.left:
        canvas.drawRRect(
          RRect.fromLTRBAndCorners(
            0,
            0,
            w / 2 - pad * 0.5,
            split,
            bottomRight: Radius.circular(w * 0.06),
          ),
          lit,
        );
      case ORPadMousePart.right:
        canvas.drawRRect(
          RRect.fromLTRBAndCorners(
            w / 2 + pad * 0.5,
            0,
            w,
            split,
            bottomLeft: Radius.circular(w * 0.06),
          ),
          lit,
        );
      case ORPadMousePart.wheel:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w / 2 - w * 0.05, h * 0.1, w * 0.1, h * 0.22),
            Radius.circular(w * 0.05),
          ),
          lit,
        );
    }
    canvas.restore();
    canvas.drawPath(
      body,
      Paint()
        ..color = const Color(0xFF111113)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_MouseGlyphPainter old) =>
      old.part != part || old.accent != accent;
}

/// Shared background for the mouse buttons and pointer puck.
class _MouseDisc extends StatelessWidget {
  const _MouseDisc({
    required this.size,
    required this.part,
    required this.pressed,
  });
  final double size;
  final ORPadMousePart part;
  final bool pressed;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: pressed ? 0.92 : 1,
    duration: ORMotion.fast,
    curve: Curves.easeOut,
    child: AnimatedContainer(
      duration: ORMotion.fast,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: pressed
            ? context.or.colors.accent.withValues(alpha: 0.55)
            : _disc,
      ),
      child: ORPadMouseGlyph(part: part, size: size * 0.5),
    ),
  );
}

/// The shared face of every virtual control.
class ORPadFace extends StatelessWidget {
  const ORPadFace({
    super.key,
    required this.width,
    required this.height,
    required this.child,
    this.radius,
    this.pressed = false,
    this.active = false,
  });

  final double width, height;

  /// Corner radius; null draws a pill (a circle when square).
  final double? radius;
  final bool pressed, active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final accent = context.or.colors.accent;
    return AnimatedScale(
      scale: pressed ? 0.92 : 1,
      duration: ORMotion.fast,
      curve: Curves.easeOut,
      child: ORPadGlass(
        width: width,
        height: height,
        borderRadius: BorderRadius.circular(
          radius ?? math.min(width, height) / 2,
        ),
        tint: pressed
            ? accent.withValues(alpha: 0.85)
            : active
            ? accent.withValues(alpha: 0.5)
            : null,
        rim: active || pressed ? accent : _rim,
        child: child,
      ),
    );
  }
}

TextStyle _labelStyle(BuildContext context, double size) =>
    context.or.text.label.copyWith(
      color: _ink,
      fontSize: size,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      shadows: const [Shadow(color: Color(0x66000000), blurRadius: 4)],
    );

/// A key or mouse button. Reports every touch that lands on it.
class ORPadButton extends StatefulWidget {
  const ORPadButton({
    super.key,
    required this.label,
    required this.width,
    required this.height,
    this.semanticLabel,
    this.glyph,
    this.active = false,
    this.enabled = true,
    this.onDown,
    this.onUp,
  });

  final String label;

  /// Draws a mouse picture instead of [label], for mouse buttons.
  final ORPadMousePart? glyph;
  final String? semanticLabel;
  final double width, height;

  /// Drawn as latched, for toggle keys.
  final bool active;
  final bool enabled;
  final VoidCallback? onDown, onUp;

  @override
  State<ORPadButton> createState() => _OUPadButtonState();
}

class _OUPadButtonState extends State<ORPadButton> {
  int? _pointer;

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    setState(() => _pointer = null);
    widget.onUp?.call();
  }

  @override
  void didUpdateWidget(ORPadButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled && _pointer != null) {
      _pointer = null;
      old.onUp?.call();
    }
  }

  @override
  void dispose() {
    if (_pointer != null) widget.onUp?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final short = math.min(widget.width, widget.height);
    final length = widget.label.characters.length;
    final size = length > 4
        ? short * 0.2
        : length > 2
        ? short * 0.24
        : length > 1
        ? short * 0.3
        : short * 0.36;
    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: !widget.enabled
            ? null
            : (event) {
                if (_pointer != null) return;
                setState(() => _pointer = event.pointer);
                widget.onDown?.call();
              },
        onPointerUp: _up,
        onPointerCancel: _up,
        child: widget.glyph != null
            ? SizedBox(
                width: widget.width,
                height: widget.height,
                child: Center(
                  child: _MouseDisc(
                    size: short,
                    part: widget.glyph!,
                    pressed: _pointer != null || widget.active,
                  ),
                ),
              )
            : ORPadFace(
                width: widget.width,
                height: widget.height,
                radius: widget.width > widget.height * 1.15
                    ? widget.height * 0.32
                    : null,
                pressed: _pointer != null,
                active: widget.active,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      widget.label,
                      style: _labelStyle(context, size),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// Left and right mouse buttons as the halves of one capsule.
class ORPadMousePair extends StatefulWidget {
  const ORPadMousePair({
    super.key,
    required this.width,
    required this.height,
    required this.leftLabel,
    required this.rightLabel,
    this.enabled = true,
    this.onButton,
  });

  final double width, height;
  final String leftLabel, rightLabel;
  final bool enabled;

  /// Button 0 (left) or 2 (right), and whether it went down.
  final void Function(int button, bool down)? onButton;

  @override
  State<ORPadMousePair> createState() => _OUPadMousePairState();
}

class _OUPadMousePairState extends State<ORPadMousePair> {
  final _held = <int, int>{}; // pointer -> button

  void _up(PointerEvent event) {
    final button = _held.remove(event.pointer);
    if (button == null) return;
    setState(() {});
    if (!_held.containsValue(button)) widget.onButton?.call(button, false);
  }

  @override
  void dispose() {
    for (final button in _held.values.toSet()) {
      widget.onButton?.call(button, false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.or.colors.accent;
    final r = widget.height / 2;
    Widget half(int button, String label, BorderRadius radius) {
      final pressed = _held.containsValue(button);
      return Expanded(
        child: AnimatedContainer(
          duration: ORMotion.fast,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pressed
                ? accent.withValues(alpha: 0.85)
                : Colors.transparent,
            borderRadius: radius,
          ),
          child: Text(label, style: _labelStyle(context, widget.height * 0.3)),
        ),
      );
    }

    return Semantics(
      label: '${widget.leftLabel} / ${widget.rightLabel}',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: !widget.enabled
            ? null
            : (event) {
                final button = event.localPosition.dx < widget.width / 2
                    ? 0
                    : 2;
                final first = !_held.containsValue(button);
                setState(() => _held[event.pointer] = button);
                if (first) widget.onButton?.call(button, true);
              },
        onPointerUp: _up,
        onPointerCancel: _up,
        child: ORPadGlass(
          width: widget.width,
          height: widget.height,
          borderRadius: BorderRadius.circular(r),
          child: Row(
            children: [
              half(
                0,
                widget.leftLabel,
                BorderRadius.horizontal(left: Radius.circular(r)),
              ),
              Container(width: 1, height: widget.height * 0.46, color: _rim),
              half(
                2,
                widget.rightLabel,
                BorderRadius.horizontal(right: Radius.circular(r)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Vertical scroll strip: the grip follows the finger and springs back.
class ORPadWheel extends StatefulWidget {
  const ORPadWheel({
    super.key,
    required this.width,
    required this.height,
    required this.semanticLabel,
    this.enabled = true,
    this.onScroll,
  });

  final double width, height;
  final String semanticLabel;
  final bool enabled;

  /// Finger travel in logical pixels; positive is downward.
  final ValueChanged<double>? onScroll;

  @override
  State<ORPadWheel> createState() => _OUPadWheelState();
}

class _OUPadWheelState extends State<ORPadWheel> {
  double _offset = 0;
  bool _dragging = false;

  void _release() => setState(() {
    _dragging = false;
    _offset = 0;
  });

  @override
  Widget build(BuildContext context) {
    final w = widget.width, h = widget.height;
    final thumbWidth = w * 0.94;
    final thumbHeight = math.min(h * 0.34, thumbWidth * 1.42);
    final travel = math.max(0.0, (h - thumbHeight) / 2);
    final accent = context.or.colors.accent;
    final arrow = thumbWidth * 0.38;
    final outline = math.max(1.5, w * 0.07);
    final thumb = AnimatedContainer(
      duration: ORMotion.fast,
      width: thumbWidth,
      height: thumbHeight,
      padding: EdgeInsets.symmetric(vertical: thumbHeight * 0.13),
      decoration: BoxDecoration(
        color: _dragging ? const Color(0xFFDADADD) : const Color(0xFFC9C9CC),
        borderRadius: BorderRadius.circular(thumbWidth * 0.26),
        border: Border.all(color: const Color(0xFF111113), width: outline),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _Triangle(up: true, width: arrow, color: accent),
          Container(
            width: thumbWidth * 0.26,
            height: thumbWidth * 0.26,
            decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
          ),
          _Triangle(up: false, width: arrow, color: accent),
        ],
      ),
    );
    return Semantics(
      label: widget.semanticLabel,
      slider: true,
      onIncrease: () => widget.onScroll?.call(60),
      onDecrease: () => widget.onScroll?.call(-60),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: !widget.enabled
            ? null
            : (_) => setState(() => _dragging = true),
        onVerticalDragUpdate: !widget.enabled
            ? null
            : (details) {
                setState(
                  () => _offset = (_offset + details.delta.dy).clamp(
                    -travel,
                    travel,
                  ),
                );
                widget.onScroll?.call(details.delta.dy);
              },
        onVerticalDragEnd: !widget.enabled ? null : (_) => _release(),
        onVerticalDragCancel: !widget.enabled ? null : _release,
        child: Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: const Color(0x8C48484B),
            borderRadius: BorderRadius.circular(w * 0.32),
          ),
          child: AnimatedSlide(
            duration: _dragging ? Duration.zero : ORMotion.normal,
            curve: ORMotion.standard,
            offset: Offset(0, _offset / h),
            child: Center(child: thumb),
          ),
        ),
      ),
    );
  }
}

/// Four-direction stick. Reports the knob position in -1..1 on each axis.
class ORPadStick extends StatefulWidget {
  const ORPadStick({
    super.key,
    required this.size,
    required this.labels,
    this.semanticLabel,
    this.enabled = true,
    this.onChanged,
  });

  final double size;

  /// Up, left, down, right.
  final List<String> labels;
  final String? semanticLabel;
  final bool enabled;
  final ValueChanged<Offset>? onChanged;

  @override
  State<ORPadStick> createState() => _OUPadStickState();
}

class _OUPadStickState extends State<ORPadStick> {
  Offset _knob = Offset.zero;
  int? _pointer;

  void _move(Offset local) {
    final r = widget.size / 2;
    var v = local - Offset(r, r);
    final max = r * 0.5;
    if (v.distance > max) v = v / v.distance * max;
    setState(() => _knob = v);
    widget.onChanged?.call(v / max);
  }

  void _release(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    setState(() => _knob = Offset.zero);
    widget.onChanged?.call(Offset.zero);
  }

  @override
  void dispose() {
    if (_pointer != null) widget.onChanged?.call(Offset.zero);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final t = _labelStyle(context, s * 0.11).copyWith(color: _faint);
    final accent = context.or.colors.accent;
    final l = widget.labels;
    return Semantics(
      label: widget.semanticLabel,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: !widget.enabled
            ? null
            : (event) {
                if (_pointer != null) return;
                _pointer = event.pointer;
                _move(event.localPosition);
              },
        onPointerMove: (event) {
          if (_pointer == event.pointer) _move(event.localPosition);
        },
        onPointerUp: _release,
        onPointerCancel: _release,
        child: ORPadFace(
          width: s,
          height: s,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: const Alignment(0, -0.74),
                child: Text(l[0], style: t),
              ),
              Align(
                alignment: const Alignment(-0.74, 0),
                child: Text(l[1], style: t),
              ),
              Align(
                alignment: const Alignment(0, 0.74),
                child: Text(l[2], style: t),
              ),
              Align(
                alignment: const Alignment(0.74, 0),
                child: Text(l[3], style: t),
              ),
              // Travel guide.
              Container(
                width: s * 0.62,
                height: s * 0.62,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x1FFFFFFF)),
                ),
              ),
              Transform.translate(
                offset: _knob,
                child: AnimatedContainer(
                  duration: ORMotion.fast,
                  width: s * 0.36,
                  height: s * 0.36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: _pointer != null
                          ? [accent, Color.lerp(accent, Colors.black, 0.2)!]
                          : const [Color(0xF24A4B52), Color(0xF22B2C31)],
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x59000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ring with a center dot. Dragging moves the remote pointer; a short touch
/// that does not move is a tap.
class ORPadCursor extends StatefulWidget {
  const ORPadCursor({
    super.key,
    required this.size,
    required this.semanticLabel,
    this.enabled = true,
    this.onMove,
    this.onTap,
  });

  final double size;
  final String semanticLabel;
  final bool enabled;
  final ValueChanged<Offset>? onMove;
  final VoidCallback? onTap;

  @override
  State<ORPadCursor> createState() => _OUPadCursorState();
}

class _OUPadCursorState extends State<ORPadCursor> {
  int? _pointer;
  double _travel = 0;
  DateTime _downAt = DateTime(0);

  void _up(PointerEvent event, {required bool cancelled}) {
    if (event.pointer != _pointer) return;
    setState(() => _pointer = null);
    final quick =
        DateTime.now().difference(_downAt) < const Duration(milliseconds: 280);
    if (!cancelled && quick && _travel < 8) widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final active = _pointer != null;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      onTap: widget.onTap,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: !widget.enabled
            ? null
            : (event) {
                if (_pointer != null) return;
                _travel = 0;
                _downAt = DateTime.now();
                setState(() => _pointer = event.pointer);
              },
        onPointerMove: (event) {
          if (event.pointer != _pointer) return;
          _travel += event.delta.distance;
          widget.onMove?.call(event.delta);
        },
        onPointerUp: (event) => _up(event, cancelled: false),
        onPointerCancel: (event) => _up(event, cancelled: true),
        child: SizedBox.square(
          dimension: s,
          child: Center(
            child: _MouseDisc(
              size: s,
              part: ORPadMousePart.wheel,
              pressed: active,
            ),
          ),
        ),
      ),
    );
  }
}

/// Round button that brings the hidden toolbar back.
class ORPadHandle extends StatelessWidget {
  const ORPadHandle({
    super.key,
    required this.size,
    required this.semanticLabel,
    this.onTap,
  });

  final double size;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: semanticLabel,
    child: Tooltip(
      message: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xCC1E1F23),
            border: Border.all(color: const Color(0x33FFFFFF)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x40000000),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Icon(
            AppIcons.menu,
            size: size * 0.5,
            color: Colors.white,
          ),
        ),
      ),
    ),
  );
}

/// Small rounded arrowhead for the scroll strip.
class _Triangle extends StatelessWidget {
  const _Triangle({required this.up, required this.width, required this.color});
  final bool up;
  final double width;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(width, width * 0.62),
    painter: _TrianglePainter(up, color),
  );
}

class _TrianglePainter extends CustomPainter {
  _TrianglePainter(this.up, this.color);
  final bool up;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final path = up
        ? (Path()
            ..moveTo(s.width / 2, 0)
            ..lineTo(s.width, s.height)
            ..lineTo(0, s.height))
        : (Path()
            ..moveTo(0, 0)
            ..lineTo(s.width, 0)
            ..lineTo(s.width / 2, s.height));
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = s.width * 0.12
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TrianglePainter old) =>
      old.up != up || old.color != color;
}
