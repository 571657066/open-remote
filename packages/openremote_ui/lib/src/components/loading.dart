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

import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import '../foundation/typography.dart';

/// Two rounded arcs. Supply [value] while pulling, omit it while waiting.
class ORLoading extends StatefulWidget {
  const ORLoading({
    super.key,
    this.value,
    this.size = 24,
    this.strokeWidth = 2,
    this.color,
    this.semanticsLabel,
  });

  final double? value;
  final double size;
  final double strokeWidth;
  final Color? color;
  final String? semanticsLabel;

  @override
  State<ORLoading> createState() => _ORLoadingState();
}

class _ORLoadingState extends State<ORLoading>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 840),
  );

  void _sync() {
    if (widget.value != null || MediaQuery.disableAnimationsOf(context)) {
      _turn.reset();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(ORLoading oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value?.clamp(0.0, 1.0);
    return Semantics(
      label:
          widget.semanticsLabel ??
          (Localizations.localeOf(context).languageCode == 'zh'
              ? '加载中'
              : 'Loading'),
      value: value == null ? null : '${(100 * value).round()}%',
      child: SizedBox.square(
        dimension: widget.size,
        child: RotationTransition(
          turns: _turn,
          child: CustomPaint(
            painter: _Arcs(
              widget.color ?? context.or.colors.accent,
              widget.strokeWidth,
              value ?? 1,
            ),
          ),
        ),
      ),
    );
  }
}

class _Arcs extends CustomPainter {
  const _Arcs(this.color, this.width, this.progress);
  final Color color;
  final double width;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || size.shortestSide <= width) return;
    final bounds = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: (size.shortestSide - width) / 2,
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(bounds, -math.pi / 2, math.pi * 1.02 * progress, false, pen);
    pen.color = color.withValues(alpha: color.a * .46);
    canvas.drawArc(bounds, math.pi * .71, math.pi * .58 * progress, false, pen);
  }

  @override
  bool shouldRepaint(_Arcs oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.width != width ||
      oldDelegate.progress != progress;
}

/// Centered page-level loading indicator reusing [ORLoading] with a short
/// description below it.
class ORLoadingState extends StatelessWidget {
  const ORLoadingState({
    super.key,
    required this.message,
    this.size = 28,
    this.strokeWidth = 2.4,
    this.color,
    this.textColor,
    this.textStyle,
    this.padding = const EdgeInsets.all(ORSpace.xl),
  });

  final String message;
  final double size;
  final double strokeWidth;
  final Color? color;
  final Color? textColor;
  final TextStyle? textStyle;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final orColors = theme.extension<ORColors>();
    final orText = theme.extension<ORTextStyles>();
    final resolvedStyle = (textStyle ??
            orText?.label ??
            theme.textTheme.bodyMedium ??
            const TextStyle(fontSize: 13))
        .copyWith(
          color: textColor ??
              orColors?.textSecondary ??
              theme.colorScheme.onSurfaceVariant,
        );
    return Center(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ORLoading(
              size: size,
              strokeWidth: strokeWidth,
              color: color,
              semanticsLabel: message.isEmpty ? null : message,
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: ORSpace.md),
              Text(
                message,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: resolvedStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An indeterminate activity strip or a rounded progress track.
class ORProgressBar extends StatelessWidget {
  const ORProgressBar({
    super.key,
    this.value,
    this.height = 4,
    this.paused = false,
  });

  final double? value;
  final double height;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return LinearProgressIndicator(
      value: value,
      minHeight: height,
      borderRadius: value == null ? null : BorderRadius.circular(ORRadius.pill),
      color: paused ? c.textTertiary : c.accent,
      backgroundColor: value == null ? Colors.transparent : c.surfaceMuted,
    );
  }
}
