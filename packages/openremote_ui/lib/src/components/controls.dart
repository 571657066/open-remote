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

import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show Factory, mapEquals;
import 'package:flutter/gestures.dart'
    show HorizontalDragGestureRecognizer, OneSequenceGestureRecognizer, TapGestureRecognizer;
import 'package:flutter/services.dart'
    show MethodChannel, StandardMessageCodec, TextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'glass_bar_button.dart';
import 'pressable.dart';

/// Toggle switch drawn by the design system, or native iOS 26 Liquid Glass
/// `UISwitch` when [ORGlassBarScope] is active and [useGlass] is true.
class ORSwitch extends StatelessWidget {
  const ORSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.useGlass = true,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool useGlass;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    if (useGlass && ORGlassBarScope.enabled(context)) {
      return SizedBox(
        width: 64,
        height: 32,
        child: _NativeSwitch(
          value: value,
          enabled: onChanged != null,
          accent: c.accent,
          dark: Theme.of(context).brightness == Brightness.dark,
          onChanged: onChanged,
        ),
      );
    }
    return ORPressable(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      selected: value,
      builder: (context, s) => AnimatedOpacity(
        duration: ORMotion.fast,
        opacity: s.enabled ? 1 : OROpacity.disabled,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value ? 1.0 : 0.0),
          duration: ORMotion.normal,
          curve: ORMotion.standard,
          builder: (context, k, thumb) => Container(
            width: 44,
            height: 26,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Color.lerp(c.border, c.accent, k),
              borderRadius: BorderRadius.circular(ORRadius.pill),
            ),
            child: Align(
              alignment: Alignment.lerp(Alignment.centerLeft, Alignment.centerRight, k)!,
              child: thumb,
            ),
          ),
          child: Container(
            width: 20,
            height: 20,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NativeSwitch extends StatefulWidget {
  const _NativeSwitch({
    required this.value,
    required this.enabled,
    required this.accent,
    required this.dark,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final Color accent;
  final bool dark;
  final ValueChanged<bool>? onChanged;

  Map<String, Object?> get properties => {
    'value': value,
    'enabled': enabled,
    'dark': dark,
    'tint': accent.toARGB32(),
  };

  @override
  State<_NativeSwitch> createState() => _NativeSwitchState();
}

class _NativeSwitchState extends State<_NativeSwitch> {
  static const _type = 'openremote_native/switch';
  static final Set<Factory<OneSequenceGestureRecognizer>> _gestures = {
    Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(HorizontalDragGestureRecognizer.new),
  };

  MethodChannel? _channel;
  Map<String, Object?>? _createdParams;
  ModalRoute<dynamic>? _route;
  Animation<double>? _routeAnimation;
  bool _offstageCheckScheduled = false;

  bool get _routeTransitioning {
    if (_route?.offstage == true) return true;
    final animation = _routeAnimation;
    return animation != null && animation.status != AnimationStatus.completed;
  }

  void _onRouteStatus(AnimationStatus status) {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _route = route;
    final next = route?.animation;
    if (next == _routeAnimation) return;
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = next;
    _routeAnimation?.addStatusListener(_onRouteStatus);
  }

  void _created(int id) {
    if (!mounted) return;
    _channel = MethodChannel('$_type/$id')
      ..setMethodCallHandler((call) async {
        if (mounted && call.method == 'changed') {
          widget.onChanged?.call(call.arguments as bool);
        }
      });
    final current = widget.properties;
    if (!mapEquals(_createdParams, current)) _update(current);
  }

  void _update(Map<String, Object?> properties) =>
      _channel?.invokeMethod<void>('update', properties);

  @override
  void didUpdateWidget(_NativeSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.properties;
    if (!mapEquals(oldWidget.properties, current)) _update(current);
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  Widget _placeholder() {
    final offTrack = widget.dark
        ? Colors.white.withValues(alpha: 0.20)
        : Colors.black.withValues(alpha: 0.14);
    final track = widget.value ? widget.accent : offTrack;
    return Opacity(
      opacity: widget.enabled ? 1.0 : OROpacity.disabled,
      child: Center(
        child: Container(
          width: 63,
          height: 28,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: track,
            borderRadius: BorderRadius.circular(ORRadius.pill),
          ),
          child: Align(
            alignment: widget.value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 37,
              height: 24,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(ORRadius.pill),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x24000000),
                    blurRadius: 4,
                    offset: Offset(0, 1.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep mid-body UiKitViews out of active route transitions (including the
    // initial Hero offstage measurement frame where ModalRoute.animation
    // temporarily reports completed) so Flutter's iOS overlay compositor does
    // not split and occlude rows painted below it or churn native views.
    if (_routeTransitioning) {
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _createdParams = null;
      if (_route?.offstage == true && !_offstageCheckScheduled) {
        _offstageCheckScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _offstageCheckScheduled = false;
          if (mounted && !_routeTransitioning) setState(() {});
        });
      }
      return _placeholder();
    }
    _createdParams ??= widget.properties;
    return UiKitView(
      viewType: _type,
      creationParams: _createdParams,
      creationParamsCodec: const StandardMessageCodec(),
      gestureRecognizers: _gestures,
      onPlatformViewCreated: _created,
    );
  }
}

/// Horizontal slider styled to match the design system (pill track, accent fill,
/// crisp white pill thumb).
class ORSlider extends StatefulWidget {
  const ORSlider({
    super.key,
    required this.value,
    this.min = 0,
    this.max = 100,
    this.onChanged,
    this.onChangeEnd,
    this.semanticLabel,
  }) : assert(max > min);

  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String? semanticLabel;

  @override
  State<ORSlider> createState() => _OUSliderState();
}

class _OUSliderState extends State<ORSlider> {
  static const double _kHeight = 28;
  static const double _kTrackHeight = 6;
  static const double _kThumbWidth = 24;
  static const double _kThumbHeight = 18;

  bool _hovered = false;
  bool _pressed = false;
  double? _lastValue;

  double _valueAt(double dx, double width) {
    final travel = (width - _kThumbWidth).clamp(1.0, double.infinity);
    final t = ((dx - _kThumbWidth / 2) / travel).clamp(0.0, 1.0);
    return widget.min + t * (widget.max - widget.min);
  }

  void _emit(double dx, double width) {
    if (widget.onChanged == null) return;
    final next = _valueAt(dx, width);
    _lastValue = next;
    widget.onChanged!(next);
  }

  void _finish() {
    final value = _lastValue;
    _lastValue = null;
    if (_pressed) setState(() => _pressed = false);
    if (value != null) widget.onChangeEnd?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final enabled = widget.onChanged != null;
    final fraction = ((widget.value - widget.min) / (widget.max - widget.min)).clamp(0.0, 1.0);
    final activeColor = enabled ? c.accent : c.textTertiary.withValues(alpha: OROpacity.disabled);
    final inactiveColor = Color.lerp(
      Colors.black.withValues(alpha: 0.14),
      Colors.white.withValues(alpha: 0.22),
      c.darkFactor,
    )!;

    return Semantics(
      slider: true,
      enabled: enabled,
      label: widget.semanticLabel,
      value: '${widget.value.round()}%',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: LayoutBuilder(builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 160.0;
          final travel = (width - _kThumbWidth).clamp(0.0, double.infinity);
          final thumbLeft = fraction * travel;
          final activeWidth = fraction == 0 ? 0.0 : (thumbLeft + _kThumbWidth / 2).clamp(0.0, width);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragDown: enabled
                ? (d) {
                    setState(() => _pressed = true);
                    _emit(d.localPosition.dx, width);
                  }
                : null,
            onHorizontalDragStart: enabled ? (d) => _emit(d.localPosition.dx, width) : null,
            onHorizontalDragUpdate: enabled ? (d) => _emit(d.localPosition.dx, width) : null,
            onHorizontalDragEnd: enabled ? (_) => _finish() : null,
            onHorizontalDragCancel: enabled ? _finish : null,
            child: SizedBox(
              height: _kHeight,
              width: width,
              child: Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [
                  // Inactive track.
                  Container(
                    height: _kTrackHeight,
                    width: width,
                    decoration: BoxDecoration(
                      color: inactiveColor,
                      borderRadius: BorderRadius.circular(ORRadius.pill),
                    ),
                  ),
                  // Active track.
                  if (activeWidth > 0)
                    Container(
                      height: _kTrackHeight,
                      width: activeWidth,
                      decoration: BoxDecoration(
                        color: activeColor,
                        borderRadius: BorderRadius.circular(ORRadius.pill),
                      ),
                    ),
                  // Pill thumb.
                  Positioned(
                    left: thumbLeft,
                    child: AnimatedScale(
                      duration: ORMotion.fast,
                      curve: ORMotion.standard,
                      scale: _pressed ? 1.05 : (_hovered && enabled ? 1.02 : 1.0),
                      child: Container(
                        width: _kThumbWidth,
                        height: _kThumbHeight,
                        decoration: BoxDecoration(
                          color: enabled ? Colors.white : Colors.white.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(ORRadius.pill),
                          border: Border.all(
                            color: Colors.black.withValues(alpha: lerpDouble(0.10, 0.20, c.darkFactor)!),
                            width: 0.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Color(_pressed ? 0x38000000 : 0x2B000000),
                              blurRadius: _pressed ? 7 : 5,
                              offset: const Offset(0, 1.5),
                            ),
                            const BoxShadow(
                              color: Color(0x14000000),
                              blurRadius: 1.5,
                              offset: Offset(0, 0.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

class ORSegment<T> {
  const ORSegment({required this.value, required this.label, this.icon});
  final T value;
  final String label;
  final IconData? icon;
}

/// Segmented control with a sliding thumb.
class ORSegmented<T> extends StatelessWidget {
  const ORSegmented({
    super.key,
    required this.segments,
    required this.value,
    this.onChanged,
    this.accentSelected = false,
  });

  final List<ORSegment<T>> segments;
  final T value;
  final ValueChanged<T>? onChanged;

  /// Fill the selected segment with the accent colour (session sheets).
  final bool accentSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final d = c.darkFactor;
    final index = segments.indexWhere((s) => s.value == value);
    final trackColor = Color.lerp(
      Colors.black.withValues(alpha: 0.055),
      Colors.white.withValues(alpha: 0.08),
      d,
    )!;
    final thumbColor = accentSelected
        ? c.accent
        : Color.lerp(c.surface, c.surfaceRaised, d)!;
    final thumbBorder = accentSelected
        ? Colors.transparent
        : Color.lerp(
            Colors.black.withValues(alpha: 0.06),
            Colors.white.withValues(alpha: 0.12),
            d,
          )!;
    final dividerColor = Color.lerp(
      Colors.black.withValues(alpha: 0.10),
      Colors.white.withValues(alpha: 0.12),
      d,
    )!;

    final enabled = onChanged != null;
    return AnimatedOpacity(
      duration: ORMotion.fast,
      opacity: enabled ? 1 : OROpacity.disabled,
      child: Container(
        height: 32,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(ORRadius.md),
        ),
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth / segments.length;
          return Stack(children: [
            // Subtle macOS-style hairlines between unselected segments.
            for (var i = 1; i < segments.length; i++)
              Positioned(
                left: w * i - 0.5,
                top: 6,
                bottom: 6,
                width: 1,
                child: AnimatedOpacity(
                  duration: ORMotion.fast,
                  opacity: (index == i || index == i - 1) ? 0.0 : 1.0,
                  child: ColoredBox(color: dividerColor),
                ),
              ),
            AnimatedPositioned(
              duration: ORMotion.normal,
              curve: ORMotion.standard,
              left: w * (index < 0 ? 0 : index),
              top: 0,
              bottom: 0,
              width: w,
              child: Container(
                decoration: BoxDecoration(
                  color: thumbColor,
                  borderRadius: BorderRadius.circular(ORRadius.md - 2.5),
                  border: Border.all(color: thumbBorder, width: 0.5),
                  boxShadow: accentSelected
                      ? [
                          BoxShadow(
                            color: c.accent.withValues(alpha: 0.28),
                            blurRadius: 6,
                            offset: const Offset(0, 1.5),
                          ),
                        ]
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: lerpDouble(0.08, 0.28, d)!),
                            blurRadius: 3,
                            offset: const Offset(0, 1),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: lerpDouble(0.05, 0.16, d)!),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
              ),
            ),
            Positioned.fill(child: Row(children: [
              for (final s in segments)
                Expanded(
                  child: ORPressable(
                    onTap: enabled ? () => onChanged!(s.value) : null,
                    selected: s.value == value,
                    semanticLabel: s.label,
                    builder: (context, st) {
                      final selected = s.value == value;
                      final fg = selected
                          ? (accentSelected ? c.onAccent : c.textPrimary)
                          : st.hovered
                              ? c.textPrimary
                              : c.textSecondary;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: ORSpace.sm),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (s.icon != null) ...[
                              Icon(s.icon, size: 14, color: fg),
                              const SizedBox(width: 5),
                            ],
                            Flexible(
                              child: Text(
                                s.label,
                                overflow: TextOverflow.ellipsis,
                                style: t.label.copyWith(
                                  color: fg,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ])),
          ]);
        }),
      ),
    );
  }
}

/// Theme-colour swatches.
class ORColorSwatchPicker extends StatelessWidget {
  const ORColorSwatchPicker({
    super.key,
    required this.colors,
    required this.selected,
    required this.onSelected,
    this.size = 26,
  });

  final List<Color> colors;
  final int selected;
  final ValueChanged<int> onSelected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Wrap(
      spacing: ORSpace.sm + 2,
      runSpacing: ORSpace.sm,
      children: [
        for (var i = 0; i < colors.length; i++)
          ORPressable(
            onTap: () => onSelected(i),
            selected: i == selected,
            builder: (context, s) => TweenAnimationBuilder<double>(
              tween: Tween(end: i == selected ? 1.0 : 0.0),
              duration: ORMotion.fast,
              builder: (context, k, child) => Container(
                width: size,
                height: size,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colors[i].withValues(alpha: k),
                    width: 2,
                  ),
                ),
                child: child,
              ),
              child: Container(
                decoration: BoxDecoration(color: colors[i], shape: BoxShape.circle),
                child: i == selected
                    ? Icon(AppIcons.check, size: size * 0.5, color: Colors.white)
                    : s.hovered
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color.lerp(
                                Colors.black.withValues(alpha: 0.08),
                                Colors.white.withValues(alpha: 0.15),
                                c.darkFactor,
                              ),
                            ),
                          )
                        : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// Single-line text input with a subtle inset background and a focus ring.
class ORTextField extends StatefulWidget {
  const ORTextField({
    super.key,
    this.controller,
    this.placeholder,
    this.prefixIcon,
    this.suffix,
    this.obscure = false,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.keyboardType,
    this.inputFormatters,
    this.autofocus = false,
    this.dense = false,
    this.toolbarSearch = false,
  });

  final TextEditingController? controller;
  final String? placeholder;
  final IconData? prefixIcon;
  final Widget? suffix;
  final bool obscure;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final bool autofocus;

  /// Compact height for toolbars (search boxes, inline path editing).
  final bool dense;

  /// Match 30px toolbar actions with a tighter focus halo inside a short header.
  final bool toolbarSearch;

  @override
  State<ORTextField> createState() => _ORTextFieldState();
}

class _ORTextFieldState extends State<ORTextField> {
  FocusNode? _ownedFocus;
  bool _focused = false;
  bool _hovered = false;

  FocusNode get _focusNode => widget.focusNode ?? (_ownedFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focused = _focusNode.hasFocus;
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(ORTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocus)?.removeListener(_onFocusChange);
      if (widget.focusNode != null) {
        _ownedFocus?.dispose();
        _ownedFocus = null;
      }
      _focused = _focusNode.hasFocus;
      _focusNode.addListener(_onFocusChange);
    }
  }

  void _onFocusChange() {
    final next = _focusNode.hasFocus;
    if (next != _focused && mounted) setState(() => _focused = next);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _ownedFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final d = c.darkFactor;
    final toolbar = widget.toolbarSearch;
    final dense = toolbar || widget.dense;
    final height = toolbar
        ? 30.0
        : dense
        ? 32.0
        : 38.0;
    // Always interpolate between opaque colours so light/dark focus transitions
    // never flash gray/white through low-alpha RGB channels.
    final restingFill = Color.lerp(
      const Color(0xFFF6F7F9),
      const Color(0xFF14151A),
      d,
    )!;
    final hoverFill = Color.lerp(
      const Color(0xFFF1F3F6),
      const Color(0xFF181A20),
      d,
    )!;
    final focusedFill = Color.lerp(
      const Color(0xFFFFFFFF),
      const Color(0xFF1C1E25),
      d,
    )!;
    final restingBorder = Color.lerp(
      const Color(0x1F0F172A),
      Colors.white.withValues(alpha: 0.09),
      d,
    )!;
    final hoverBorder = Color.lerp(
      const Color(0x330F172A),
      Colors.white.withValues(alpha: 0.16),
      d,
    )!;
    final textStyle = (dense ? t.label : t.body).copyWith(
      fontSize: dense ? 13 : 13.5,
      color: c.textPrimary,
      height: 1.25,
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: _focused ? 1.0 : 0.0),
        duration: ORMotion.fast,
        curve: ORMotion.standard,
        builder: (context, focusT, child) {
          final idleFill = _hovered ? hoverFill : restingFill;
          final idleBorder = _hovered ? hoverBorder : restingBorder;
          final fillColor = Color.lerp(idleFill, focusedFill, focusT)!;
          final borderColor = Color.lerp(idleBorder, c.accent, focusT)!;
          final glowAlpha = lerpDouble(0.20, 0.28, d)! * focusT;

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _focusNode.requestFocus,
            child: Container(
              height: height,
              padding: EdgeInsets.symmetric(
                horizontal: dense ? ORSpace.sm + 2 : ORSpace.md,
              ),
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(
                  toolbar ? ORRadius.md + 2 : ORRadius.md,
                ),
                border: Border.all(
                  color: borderColor,
                  width: lerpDouble(0.85, toolbar ? 1.0 : 1.25, focusT)!,
                ),
                boxShadow: glowAlpha <= 0.005
                    ? null
                    : [
                        BoxShadow(
                          color: c.accent.withValues(alpha: glowAlpha),
                          blurRadius: (toolbar ? 4 : 8) * focusT,
                          spreadRadius: toolbar ? 0 : 0.5 * focusT,
                        ),
                      ],
              ),
              child: child,
            ),
          );
        },
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.prefixIcon != null)
              Padding(
                padding: const EdgeInsets.only(right: ORSpace.sm),
                child: Icon(
                  widget.prefixIcon,
                  size: dense ? 15 : 16,
                  color: _focused ? c.accent : c.textTertiary,
                ),
              ),
            Expanded(
              child: TextField(
                controller: widget.controller,
                obscureText: widget.obscure,
                onChanged: widget.onChanged,
                onSubmitted: widget.onSubmitted,
                focusNode: _focusNode,
                keyboardType: widget.keyboardType,
                inputFormatters: widget.inputFormatters,
                autofocus: widget.autofocus,
                textAlignVertical: TextAlignVertical.center,
                style: textStyle,
                cursorColor: c.accent,
                cursorWidth: 1.5,
                decoration: InputDecoration.collapsed(
                  hintText: widget.placeholder,
                  hintStyle: textStyle.copyWith(color: c.textTertiary),
                ),
              ),
            ),
            if (widget.suffix != null)
              Padding(
                padding: const EdgeInsets.only(left: ORSpace.xs),
                child: widget.suffix,
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact binary selection for list rows and dialogs.
class ORCheckbox extends StatelessWidget {
  const ORCheckbox({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return Checkbox(
      value: value,
      onChanged: (next) => onChanged(next!),
      activeColor: c.accent,
      checkColor: c.onAccent,
      side: BorderSide(color: c.textTertiary, width: 1.4),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}
