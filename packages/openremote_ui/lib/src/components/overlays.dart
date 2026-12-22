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

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/platform_profile.dart';
import '../foundation/theme.dart';
import '../foundation/tokens.dart';
import 'buttons.dart';
import 'native_blur.dart';
import 'navigation.dart';
import 'pressable.dart';
import 'surfaces.dart';

final _toastDecks = Expando<_ToastDeckController>();

class _ToastRecord {
  _ToastRecord({
    required this.id,
    required this.message,
    required this.fallbackTheme,
    required this.baseDuration,
    this.actionLabel,
    this.onAction,
    this.surfaceKey,
  });

  final int id;
  final String message;
  final CapturedThemes fallbackTheme;
  final Duration baseDuration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Key? surfaceKey;

  bool get hasAction => onAction != null && actionLabel != null;
  bool exiting = false;
  bool promoted = false;
  Timer? exitTimer;
  Timer? hardTimer;
  void Function()? triggerExit;
}

class _ToastDeckController {
  _ToastDeckController(this.overlay);

  static const _maxVisible = 5;
  static const _exitDuration = Duration(milliseconds: 360);

  final OverlayState overlay;
  final List<_ToastRecord> _items = [];
  int _nextId = 0;
  OverlayEntry? _entry;
  VoidCallback? _onChanged;

  VoidCallback push(_ToastRecord record) {
    if (!overlay.mounted) return () {};

    // Newest toast goes to the front (index 0); existing active toasts tuck
    // behind it as a layered frosted-glass stack.
    for (final existing in _items) {
      if (!existing.exiting) {
        existing.exitTimer?.cancel();
        existing.hardTimer?.cancel();
        existing.promoted = true;
      }
    }
    _items.insert(0, record);

    // Keep the deck bounded if spammed rapidly.
    final active = _items.where((e) => !e.exiting).toList();
    if (active.length > _maxVisible) {
      for (final extra in active.skip(_maxVisible)) {
        _removeImmediately(extra);
      }
    }

    _ensureMounted();
    _scheduleFront();
    _onChanged?.call();
    return () => dismiss(record);
  }

  void _ensureMounted() {
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) => _ToastDeckOverlay(controller: this),
    );
    overlay.insert(_entry!);
  }

  void _scheduleFront() {
    final front = _items.where((e) => !e.exiting).firstOrNull;
    if (front == null) return;
    if (front.hardTimer != null && front.hardTimer!.isActive) return;

    // Fresh front toast gets its full base duration; a card promoted forward
    // from behind gets a snappy hold so stacked toasts clear briskly one by one.
    final hold = front.promoted && !front.hasAction
        ? const Duration(milliseconds: 1200)
        : front.baseDuration;
    final exitDelayMs = math.max(0, hold.inMilliseconds - _exitDuration.inMilliseconds - 20);
    front.exitTimer?.cancel();
    front.hardTimer?.cancel();
    front.exitTimer = Timer(Duration(milliseconds: exitDelayMs), () => dismiss(front));
    front.hardTimer = Timer(hold, () => _removeImmediately(front));
  }

  void dismiss(_ToastRecord record) {
    if (!_items.contains(record) || record.exiting) return;
    record.exiting = true;
    record.exitTimer?.cancel();
    if (record.triggerExit != null) {
      record.triggerExit!();
    } else {
      _removeImmediately(record);
    }
    _onChanged?.call();
  }

  void onExitFinished(_ToastRecord record) {
    _removeImmediately(record);
  }

  void _removeImmediately(_ToastRecord record) {
    record.exitTimer?.cancel();
    record.hardTimer?.cancel();
    if (!_items.remove(record)) return;
    if (_items.isEmpty) {
      _entry?.remove();
      _entry?.dispose();
      _entry = null;
      _onChanged = null;
    } else {
      _scheduleFront();
      _onChanged?.call();
    }
  }

  void cleanupOnUnmount() {
    for (final item in _items) {
      item.exitTimer?.cancel();
      item.hardTimer?.cancel();
    }
    _items.clear();
    _entry = null;
    _onChanged = null;
  }
}

/// Shows one transient misty frosted-glass toast centred in the current window.
/// Multiple concurrent toasts stack into a layered deck and dissolve away one
/// by one as the card behind glides smoothly forward.
VoidCallback? showOUToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Key? surfaceKey,
}) {
  // A navigator's own context (e.g. a global navigator key) sits above its
  // overlay, so look the overlay up through the navigator too.
  final overlay = Overlay.maybeOf(context, rootOverlay: true) ??
      (context is StatefulElement && context.state is NavigatorState
          ? (context.state as NavigatorState).overlay
          : null);
  if (overlay == null) return null;
  final deck = _toastDecks[overlay] ??= _ToastDeckController(overlay);
  final fallbackTheme = InheritedTheme.capture(from: context, to: overlay.context);
  final hasAction = onAction != null && actionLabel != null;
  return deck.push(
    _ToastRecord(
      id: deck._nextId++,
      message: message,
      fallbackTheme: fallbackTheme,
      baseDuration: Duration(seconds: hasAction ? 6 : 2),
      actionLabel: actionLabel,
      onAction: onAction,
      surfaceKey: surfaceKey,
    ),
  );
}

class _ToastDeckOverlay extends StatefulWidget {
  const _ToastDeckOverlay({required this.controller});

  final _ToastDeckController controller;

  @override
  State<_ToastDeckOverlay> createState() => _ToastDeckOverlayState();
}

class _ToastDeckOverlayState extends State<_ToastDeckOverlay> {
  @override
  void initState() {
    super.initState();
    widget.controller._onChanged = () {
      if (mounted) setState(() {});
    };
  }

  @override
  void dispose() {
    widget.controller.cleanupOnUnmount();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.controller._items;
    // Compute visual stack depth among non-exiting cards (0 = front-most).
    final depths = <int, int>{};
    var depth = 0;
    for (final item in items) {
      if (item.exiting) {
        depths[item.id] = 0;
      } else {
        depths[item.id] = depth++;
      }
    }

    return Positioned.fill(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ORSpace.md),
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                // Paint back-to-front so index 0 sits visually on top.
                for (final item in items.reversed)
                  _ToastDeckItem(
                    key: ValueKey(item.id),
                    record: item,
                    depth: depths[item.id] ?? 0,
                    onDismissAction: () => widget.controller.dismiss(item),
                    onExitFinished: () => widget.controller.onExitFinished(item),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastDeckItem extends StatefulWidget {
  const _ToastDeckItem({
    super.key,
    required this.record,
    required this.depth,
    required this.onDismissAction,
    required this.onExitFinished,
  });

  final _ToastRecord record;
  final int depth;
  final VoidCallback onDismissAction;
  final VoidCallback onExitFinished;

  @override
  State<_ToastDeckItem> createState() => _ToastDeckItemState();
}

class _ToastDeckItemState extends State<_ToastDeckItem>
    with SingleTickerProviderStateMixin {
  static const _enterDuration = Duration(milliseconds: 400);
  static const _exitDuration = Duration(milliseconds: 360);
  static const double _blurPad = 64;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _enterDuration,
    reverseDuration: _exitDuration,
  );
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    widget.record.triggerExit = _startExit;
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && _exiting) {
        widget.onExitFinished();
      }
    });
    _controller.forward();
  }

  void _startExit() {
    if (!mounted || _exiting) return;
    _exiting = true;
    _controller.reverse();
  }

  @override
  void dispose() {
    widget.record.triggerExit = null;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final interactive = widget.depth == 0 && !_exiting;

    // Prefer the live Theme from the overlay's ancestor MaterialApp so
    // switching light/dark mode updates visible toasts immediately; only fall
    // back to the captured theme when the overlay lacks ORColors.
    final hasLiveTheme = Theme.of(context).extension<ORColors>() != null;
    Widget buildWithTheme(BuildContext context) {
      final c = context.or.colors;
      final d = c.darkFactor;
      // The root overlay has no DefaultTextStyle above it, so replace the
      // debug style with the live design-system label style.
      final liveStyle = context.or.text.label.copyWith(
        color: c.textPrimary,
        decoration: TextDecoration.none,
      );
      final radius = BorderRadius.circular(ORRadius.lg + 2);
      final glassBase = Color.lerp(
        const Color(0xFFFFFFFF),
        const Color(0xFF282A31),
        d,
      )!;
      final fillAlpha = lerpDouble(0.86, 0.84, d)!;
      final outerBorder = Color.lerp(
        const Color(0x1E0F172A),
        Colors.white.withValues(alpha: 0.16),
        d,
      )!;
      final contactShadow = Colors.black.withValues(
        alpha: lerpDouble(0.10, 0.38, d)!,
      );
      final ambientShadow = Colors.black.withValues(
        alpha: lerpDouble(0.20, 0.62, d)!,
      );

      final card = KeyedSubtree(
        key: record.surfaceKey,
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: outerBorder, width: 0.85),
                    boxShadow: [
                      BoxShadow(
                        color: contactShadow,
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                      BoxShadow(
                        color: ambientShadow,
                        blurRadius: 42,
                        spreadRadius: 2,
                        offset: const Offset(0, 16),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: glassBase.withValues(alpha: fillAlpha),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ORSpace.lg + 2,
                ORSpace.sm + 2,
                ORSpace.sm + 4,
                ORSpace.sm + 2,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Semantics(
                  liveRegion: true,
                  child: DefaultTextStyle(
                    style: liveStyle,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: IgnorePointer(child: Text(record.message)),
                        ),
                        if (record.hasAction) ...[
                          const SizedBox(width: ORSpace.sm),
                          ORButton(
                            label: record.actionLabel!,
                            size: ORButtonSize.small,
                            variant: ORButtonVariant.secondary,
                            onPressed: () {
                              widget.onDismissAction();
                              record.onAction!();
                            },
                          ),
                        ],
                        const SizedBox(width: ORSpace.xs + 2),
                        _ToastCloseButton(onTap: widget.onDismissAction),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

      final clampedDepth = widget.depth.clamp(0, 3).toDouble();

      return IgnorePointer(
        ignoring: !interactive,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: clampedDepth),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          builder: (context, depthT, child) {
            // Smoothly tuck older cards upward and slightly smaller behind
            // the front toast so the stack reads like layered frosted glass.
            final offsetY = -depthT * 13.0 + (depthT > 1 ? (depthT - 1) * 2.0 : 0.0);
            final stackScale = (1.0 - depthT * 0.065).clamp(0.78, 1.0);
            final depthOpacity = depthT <= 2.0
                ? (1.0 - depthT * 0.26).clamp(0.0, 1.0)
                : ((3.0 - depthT) * 0.48).clamp(0.0, 1.0);

            return Transform.translate(
              offset: Offset(0, offsetY),
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, inner) {
                  final o = _opticalValues(
                    _controller.value,
                    exiting: _exiting,
                    enterScale: 1.24,
                    exitScale: 1.20,
                  );
                  final mistSigma = (1.0 - o.clarity) * 22.0;
                  final totalOpacity = (o.opacity * depthOpacity).clamp(0.0, 1.0);
                  final totalScale = o.scale * stackScale;
                  final backdropAlpha = (o.backdropOpacity * depthOpacity).clamp(0.0, 1.0);

                  return Transform.scale(
                    scale: totalScale,
                    alignment: Alignment.center,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Padding(
                              padding: const EdgeInsets.all(_blurPad),
                              child: Opacity(
                                opacity: backdropAlpha,
                                child: ClipRRect(
                                  borderRadius: radius,
                                  child: BackdropFilter(
                                    filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                                    child: const SizedBox.expand(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Opacity(
                          opacity: totalOpacity,
                          child: ImageFiltered(
                            enabled: mistSigma > 0.05,
                            imageFilter: ImageFilter.blur(
                              sigmaX: mistSigma,
                              sigmaY: mistSigma,
                              tileMode: TileMode.decal,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(_blurPad),
                              child: inner,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
                child: child,
              ),
            );
          },
          child: card,
        ),
      );
    }

    if (hasLiveTheme) return buildWithTheme(context);
    return record.fallbackTheme.wrap(Builder(builder: buildWithTheme));
  }
}

class _ToastCloseButton extends StatelessWidget {
  const _ToastCloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    return ORPressable(
      onTap: onTap,
      semanticLabel: 'Close',
      builder: (context, s) => TweenAnimationBuilder<double>(
        tween: Tween(end: s.pressed ? 1.0 : s.hovered ? 0.5 : 0.0),
        duration: ORMotion.fast,
        builder: (context, k, _) => Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: k <= 0.5
                ? Color.lerp(Colors.transparent, c.hover, k * 2)
                : Color.lerp(c.hover, c.pressed, (k - 0.5) * 2),
          ),
          child: Icon(
            AppIcons.close,
            size: 13,
            color: Color.lerp(c.textTertiary, c.textPrimary, (k * 2).clamp(0.0, 1.0)),
          ),
        ),
      ),
    );
  }
}

/// Shows or hides an in-tree overlay (such as the desktop remote-session
/// control centre menu) with OpenRemote's optical condense-in / disperse-out
/// transition. Unmounts [child] once dismissed so closed menus never block hits.
class OROpticalReveal extends StatefulWidget {
  const OROpticalReveal({
    super.key,
    required this.visible,
    required this.child,
    this.alignment = Alignment.topRight,
    this.duration = const Duration(milliseconds: 280),
    this.reverseDuration = const Duration(milliseconds: 240),
    this.enterScale = 1.08,
    this.exitScale = 1.06,
    this.maxSigma = 14.0,
    this.onMountedChanged,
  });

  final bool visible;
  final Widget child;
  final AlignmentGeometry alignment;
  final Duration duration;
  final Duration reverseDuration;
  final double enterScale;
  final double exitScale;
  final double maxSigma;

  /// Fired when [child] mounts (entering) or unmounts (after exit finishes).
  final ValueChanged<bool>? onMountedChanged;

  @override
  State<OROpticalReveal> createState() => _OROpticalRevealState();
}

class _OROpticalRevealState extends State<OROpticalReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1.0 : 0.0,
    duration: widget.duration,
    reverseDuration: widget.reverseDuration,
  );
  late bool _mounted = widget.visible;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && !widget.visible && _mounted) {
        setState(() => _mounted = false);
        widget.onMountedChanged?.call(false);
      }
    });
  }

  @override
  void didUpdateWidget(OROpticalReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (widget.visible) {
        if (!_mounted) {
          _mounted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _mounted) widget.onMountedChanged?.call(true);
          });
        }
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_mounted) return const SizedBox.shrink();
    return IgnorePointer(
      ignoring: !widget.visible,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final exiting = _controller.status == AnimationStatus.reverse;
          final o = _opticalValues(
            _controller.value,
            exiting: exiting,
            enterScale: widget.enterScale,
            exitScale: widget.exitScale,
          );
          final mistSigma = (1.0 - o.clarity) * widget.maxSigma;
          return ORBlurOpacityScope(
            opacity: o.backdropOpacity,
            child: Transform.scale(
              scale: o.scale,
              alignment: widget.alignment,
              child: Opacity(
                opacity: o.opacity,
                child: ImageFiltered(
                  enabled: mistSigma > 0.05,
                  imageFilter: ImageFilter.blur(
                    sigmaX: mistSigma,
                    sigmaY: mistSigma,
                    tileMode: TileMode.decal,
                  ),
                  child: child,
                ),
              ),
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// Computes optical condense-in / disperse-out animation parameters from a
/// normalized progress value [v] in 0..1.
({double opacity, double clarity, double scale, double backdropOpacity}) _opticalValues(
  double v, {
  required bool exiting,
  required double enterScale,
  required double exitScale,
}) {
  final double opacity;
  final double clarity;
  final double scale;
  if (exiting) {
    final p = (1.0 - v).clamp(0.0, 1.0);
    clarity = (1.0 - Curves.easeInOutCubic.transform(p)).clamp(0.0, 1.0);
    scale = lerpDouble(1.0, exitScale, Curves.easeInCubic.transform(p))!;
    final fadeP = ((p - 0.14) / 0.86).clamp(0.0, 1.0);
    opacity = (1.0 - Curves.easeInQuad.transform(fadeP)).clamp(0.0, 1.0);
  } else {
    final fadeP = (v / 0.36).clamp(0.0, 1.0);
    opacity = Curves.easeOutCubic.transform(fadeP).clamp(0.0, 1.0);
    clarity = Curves.easeOutQuart.transform(v).clamp(0.0, 1.0);
    scale = lerpDouble(enterScale, 1.0, Curves.easeOutQuart.transform(v))!;
  }
  final backdropOpacity = (clarity * clarity * opacity).clamp(0.0, 1.0);
  return (
    opacity: opacity,
    clarity: clarity,
    scale: scale,
    backdropOpacity: backdropOpacity,
  );
}

/// Shows a centred modal with the design-system scrim and the same optical
/// condense-in / disperse-out transition used by toasts and popovers.
Future<T?> showOUDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  RouteSettings? routeSettings,
}) {
  final c = context.or.colors;
  return showGeneralDialog<T>(
    context: context,
    routeSettings: routeSettings,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: c.scrim,
    transitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (context, _, _) => SafeArea(
      child: LayoutBuilder(
        builder: (context, viewport) => Padding(
          padding: MediaQuery.viewInsetsOf(context),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(480.0, viewport.maxHeight * 0.74),
              ),
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, a, _, child) => _OROpticalDialogTransition(
      animation: a,
      child: child,
    ),
  );
}

class _OROpticalDialogTransition extends StatelessWidget {
  const _OROpticalDialogTransition({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final exiting = animation.status == AnimationStatus.reverse;
        final o = _opticalValues(
          animation.value,
          exiting: exiting,
          enterScale: 1.12,
          exitScale: 1.10,
        );
        final mistSigma = (1.0 - o.clarity) * 18.0;
        return Transform.scale(
          scale: o.scale,
          alignment: Alignment.center,
          child: Opacity(
            opacity: o.opacity,
            child: ImageFiltered(
              enabled: mistSigma > 0.05,
              imageFilter: ImageFilter.blur(
                sigmaX: mistSigma,
                sigmaY: mistSigma,
                tileMode: TileMode.decal,
              ),
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// Dialog card: optional hero icon, title, body and an action row. On phones
/// it stretches to the screen width minus the page padding.
class ORDialog extends StatelessWidget {
  const ORDialog({
    super.key,
    this.title,
    this.icon,
    this.hero,
    required this.child,
    this.actions = const [],
    this.width = 440,
    this.showClose = true,
    this.closeTooltip = 'Close',
    this.padding = const EdgeInsets.all(ORSpace.xl),
    this.scrollBody = true,
  });

  final String? title;
  final IconData? icon;

  /// Optional branded graphic centred above [title] (replaces [icon]).
  final Widget? hero;
  final Widget child;
  final List<Widget> actions;
  final double width;

  /// Top-right close button, matching desktop utility windows and dialogs.
  final bool showClose;
  final String closeTooltip;

  /// Inner padding around the title, body and actions. Override when a dialog
  /// paints its own header band flush against the rounded frame.
  final EdgeInsetsGeometry padding;

  /// Wraps [child] in a vertical scroll view so tall content fits inside the
  /// dialog's max-height cap. Set false when [child] manages its own inner
  /// scrolling (for example, a fixed header with a scrollable body box).
  final bool scrollBody;

  @override
  Widget build(BuildContext context) {
    final c = context.or.colors;
    final t = context.or.text;
    final m = context.or.metrics;
    final maxW = MediaQuery.sizeOf(context).width - m.pagePadding * 2;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width < maxW ? width : maxW),
        child: Container(
          decoration: BoxDecoration(
            color: Color.lerp(c.surface, c.surfaceRaised, c.darkFactor),
            borderRadius: BorderRadius.circular(ORRadius.xl),
            border: Border.all(color: c.border, width: 0.6),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: lerpDouble(0.18, 0.5, c.darkFactor)!),
                blurRadius: 40,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: Stack(children: [
            // Content that changes height (another tab, an error line)
            // glides to its new size instead of jumping.
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: Padding(
                padding: padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (hero != null) ...[Center(child: hero!), const SizedBox(height: ORSpace.lg)]
                    else if (icon != null) ...[
                      Center(
                        child: Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
                          child: Icon(
                            icon,
                            color: c.accent,
                            size: 28,
                            opticalSize: AppIcons.opticalSizeFor(28),
                          ),
                        ),
                      ),
                      const SizedBox(height: ORSpace.lg),
                    ],
                    if (title != null) ...[
                      // Keep a wrapped title clear of the close button (both
                      // sides when centred).
                      Padding(
                        padding: showClose && hero == null && icon == null
                            ? const EdgeInsets.only(right: 28)
                            : showClose
                                ? const EdgeInsets.symmetric(horizontal: 28)
                                : EdgeInsets.zero,
                        child: Text(
                          title!,
                          style: t.title,
                          textAlign: hero != null || icon != null ? TextAlign.center : TextAlign.start,
                        ),
                      ),
                      const SizedBox(height: ORSpace.md),
                    ],
                    Flexible(
                      child: scrollBody
                          ? SingleChildScrollView(primary: false, child: child)
                          : child,
                    ),
                    if (actions.isNotEmpty) ...[
                      const SizedBox(height: ORSpace.xl),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (var i = 0; i < actions.length; i++) ...[
                            if (i > 0) const SizedBox(width: ORSpace.sm),
                            if (m.isPhone) Expanded(child: actions[i]) else actions[i],
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (showClose)
              Positioned(
                top: ORSpace.sm,
                right: ORSpace.sm,
                child: ORIconButtonLite(
                  icon: AppIcons.close,
                  tooltip: closeTooltip,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Shows [builder] anchored to the widget at [anchor] (below it, aligned to
/// its right edge by default), clamped to the screen. Tapping outside closes.
Future<T?> showOUPopover<T>(
  BuildContext anchor, {
  required WidgetBuilder builder,
  bool alignRight = true,
  double gap = 6,
}) {
  final box = anchor.findRenderObject() as RenderBox;
  final overlay = Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  const double bleed = 44;
  return showGeneralDialog<T>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, _) => LayoutBuilder(
      builder: (context, constraints) => ORPopoverScope(
        anchor: rect,
        overlaySize: constraints.biggest,
        alignRight: alignRight,
        animation: animation,
        bleed: bleed,
        child: CustomSingleChildLayout(
          delegate: _PopoverLayout(rect, alignRight, gap, bleed),
          child: Material(
            type: MaterialType.transparency,
            child: Builder(builder: builder),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, _, _, child) => child,
  );
}

/// Package-internal scope exposed by [showOUPopover] so [ORPopoverCard] and
/// [ORMenuPanel] can share the exact anchor geometry and optical transition.
class ORPopoverScope extends InheritedWidget {
  const ORPopoverScope({
    super.key,
    required this.anchor,
    required this.overlaySize,
    required this.alignRight,
    required this.animation,
    required this.bleed,
    required super.child,
  });

  final Rect anchor;
  final Size overlaySize;
  final bool alignRight;
  final Animation<double> animation;
  final double bleed;

  static ORPopoverScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ORPopoverScope>();

  @override
  bool updateShouldNotify(ORPopoverScope old) =>
      old.anchor != anchor ||
      old.overlaySize != overlaySize ||
      old.alignRight != alignRight ||
      old.animation != animation ||
      old.bleed != bleed;
}

double _popoverLeft(Size overlaySize, Rect anchor, bool alignRight, double childWidth) {
  final double idealX;
  if (anchor.width < 52) {
    // Narrow icon buttons (like macOS toolbar items): leave breathing room so
    // the popover arrow sits inside the flat top edge rather than the corner.
    idealX = alignRight
        ? anchor.center.dx + 28 - childWidth
        : anchor.center.dx - 28;
  } else {
    idealX = alignRight ? anchor.right - childWidth : anchor.left;
  }
  final maxLeft = math.max(8.0, overlaySize.width - childWidth - 8);
  return idealX.clamp(8.0, maxLeft);
}

class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout(this.anchor, this.alignRight, this.gap, this.bleed);
  final Rect anchor;
  final bool alignRight;
  final double gap;
  final double bleed;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      c.loosen().deflate(const EdgeInsets.all(8));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final visualW = math.max(0.0, child.width - bleed * 2);
    final visualH = math.max(0.0, child.height - bleed * 2);
    final x = _popoverLeft(size, anchor, alignRight, visualW);
    var y = anchor.bottom + gap;
    if (y + visualH > size.height - 8) y = anchor.top - gap - visualH;
    y = y.clamp(8.0, math.max(8.0, size.height - visualH - 8));
    return Offset(x - bleed, y - bleed);
  }

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      old.anchor != anchor ||
      old.alignRight != alignRight ||
      old.gap != gap ||
      old.bleed != bleed;
}

/// Wraps a rounded frosted-glass panel (such as [ORMenuPanel]) with the same
/// two-layer optical focus transition when shown inside [showOUPopover].
Widget wrapPopoverOpticalSurface(
  BuildContext context, {
  required BorderRadius borderRadius,
  required Widget child,
  double blurSigma = 24,
}) {
  final scope = ORPopoverScope.maybeOf(context);
  if (scope == null) return child;
  final nativeBlur = ORNativeBlurScope.isActive(context);
  final pointsUp = scope.anchor.bottom <= scope.overlaySize.height * 0.72;
  final bleed = scope.bleed;

  return AnimatedBuilder(
    animation: scope.animation,
    builder: (context, content) {
      final exiting = scope.animation.status == AnimationStatus.reverse;
      final o = _opticalValues(
        scope.animation.value,
        exiting: exiting,
        enterScale: 1.10,
        exitScale: 1.08,
      );
      final mistSigma = (1.0 - o.clarity) * 14.0;
      return ORBlurOpacityScope(
        opacity: o.backdropOpacity,
        child: Transform.scale(
          scale: o.scale,
          alignment: Alignment(scope.alignRight ? 0.65 : -0.65, pointsUp ? -0.75 : 0.75),
          child: Stack(
            children: [
              if (!nativeBlur)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Padding(
                      padding: EdgeInsets.all(bleed),
                      child: Opacity(
                        opacity: o.backdropOpacity,
                        child: ClipRRect(
                          borderRadius: borderRadius,
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Opacity(
                opacity: o.opacity,
                child: ImageFiltered(
                  enabled: mistSigma > 0.05,
                  imageFilter: ImageFilter.blur(
                    sigmaX: mistSigma,
                    sigmaY: mistSigma,
                    tileMode: TileMode.decal,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(bleed),
                    child: content,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
    child: child,
  );
}

/// Popover card used with [showOUPopover], featuring a macOS-style pointer
/// arrow aligned to the trigger widget and a two-layer optical focus transition.
class ORPopoverCard extends StatelessWidget {
  const ORPopoverCard({
    super.key,
    required this.child,
    this.width = 280,
    this.padding,
    this.showArrow = true,
  });

  final Widget child;
  final double width;
  final EdgeInsetsGeometry? padding;
  final bool showArrow;

  static const double _arrowWidth = 18;
  static const double _arrowHeight = 9;

  @override
  Widget build(BuildContext context) {
    final scope = showArrow ? ORPopoverScope.maybeOf(context) : null;
    if (scope == null) {
      return SizedBox(
        width: width,
        child: ORGlass.popover(
          padding: padding ?? const EdgeInsets.all(ORSpace.lg),
          child: child,
        ),
      );
    }

    final c = context.or.colors;
    final profile = context.or.platform;
    final nativeBlur = ORNativeBlurScope.isActive(context);
    final bleed = scope.bleed;
    final effectiveWidth = math.min(width, math.max(120.0, scope.overlaySize.width - 16));
    final left = _popoverLeft(scope.overlaySize, scope.anchor, scope.alignRight, effectiveWidth);
    final rawArrowX = scope.anchor.center.dx - left;
    final pointsUp = scope.anchor.bottom <= scope.overlaySize.height * 0.72;

    final d = c.darkFactor;
    final e = profile.popover;
    final (rawTintAlpha, blur, highlight) = switch (e) {
      ORMaterialEffect.liquidGlass => (lerpDouble(0.84, 0.78, d)!, 24.0, true),
      ORMaterialEffect.vibrancy => (lerpDouble(0.84, 0.78, d)!, 26.0, false),
      ORMaterialEffect.mica => (lerpDouble(0.88, 0.86, d)!, 32.0, false),
      ORMaterialEffect.acrylic => (lerpDouble(0.84, 0.80, d)!, 26.0, false),
      ORMaterialEffect.blur => (lerpDouble(0.86, 0.82, d)!, 22.0, false),
      ORMaterialEffect.flat => (1.0, 0.0, false),
    };
    final tintAlpha = nativeBlur ? lerpDouble(0.68, 0.56, d)! : rawTintAlpha;
    final base = Color.lerp(const Color(0xFFFFFFFF), const Color(0xFF282A31), d)!;
    final borderColor = Color.lerp(
      const Color(0x1E0F172A),
      Colors.white.withValues(alpha: 0.16),
      d,
    )!;
    final shadowColor = Colors.black.withValues(alpha: lerpDouble(0.18, 0.54, d)!);

    final clipper = _PopoverBubbleClipper(
      radius: ORRadius.lg,
      arrowX: rawArrowX,
      arrowWidth: _arrowWidth,
      arrowHeight: _arrowHeight,
      pointsUp: pointsUp,
    );

    final arrowAlignX = ((rawArrowX / effectiveWidth) * 2 - 1).clamp(-0.85, 0.85);
    Widget bubble = SizedBox(
      width: effectiveWidth,
      child: CustomPaint(
        painter: _PopoverShadowPainter(
          clipper: clipper,
          shadowColor: shadowColor,
        ),
        foregroundPainter: _PopoverBorderPainter(
          clipper: clipper,
          borderColor: borderColor,
          strokeWidth: highlight ? 0.9 : 0.75,
        ),
        child: ClipPath(
          clipper: clipper,
          child: Container(
            padding: (padding ?? const EdgeInsets.all(ORSpace.lg)).add(
              EdgeInsets.only(
                top: pointsUp ? _arrowHeight : 0,
                bottom: pointsUp ? 0 : _arrowHeight,
              ),
            ),
            color: base.withValues(alpha: tintAlpha),
            child: child,
          ),
        ),
      ),
    );
    if (nativeBlur) {
      bubble = ORNativeBlurRegion(
        borderRadius: BorderRadius.circular(ORRadius.lg),
        inset: EdgeInsets.only(
          top: pointsUp ? _arrowHeight : 0,
          bottom: pointsUp ? 0 : _arrowHeight,
        ),
        child: bubble,
      );
    }

    return AnimatedBuilder(
      animation: scope.animation,
      builder: (context, content) {
        final exiting = scope.animation.status == AnimationStatus.reverse;
        final o = _opticalValues(
          scope.animation.value,
          exiting: exiting,
          enterScale: 1.14,
          exitScale: 1.11,
        );
        final mistSigma = (1.0 - o.clarity) * 16.0;

        return ORBlurOpacityScope(
          opacity: o.backdropOpacity,
          child: Transform.scale(
            scale: o.scale,
            alignment: Alignment(arrowAlignX, pointsUp ? -0.75 : 0.75),
            child: Stack(
              children: [
                if (blur > 0 && !nativeBlur)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.all(bleed),
                        child: Opacity(
                          opacity: o.backdropOpacity,
                          child: ClipPath(
                            clipper: clipper,
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Opacity(
                  opacity: o.opacity,
                  child: ImageFiltered(
                    enabled: mistSigma > 0.05,
                    imageFilter: ImageFilter.blur(
                      sigmaX: mistSigma,
                      sigmaY: mistSigma,
                      tileMode: TileMode.decal,
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(bleed),
                      child: content,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      child: bubble,
    );
  }
}

Path _buildPopoverPath(
  Size size, {
  required double radius,
  required double arrowX,
  required double arrowWidth,
  required double arrowHeight,
  required bool pointsUp,
}) {
  final w = size.width;
  final h = size.height;
  final r = math.min(radius, math.min(w / 2, (h - arrowHeight) / 2));
  final hw = arrowWidth / 2;
  const fillet = 3.0;
  const tipR = 2.0;
  final minAx = r + hw + fillet + 1;
  final maxAx = math.max(minAx, w - r - hw - fillet - 1);
  final ax = arrowX.clamp(minAx, maxAx);

  final top = pointsUp ? arrowHeight : 0.0;
  final bottom = pointsUp ? h : h - arrowHeight;
  final path = Path();

  path.moveTo(0, top + r);
  path.arcToPoint(Offset(r, top), radius: Radius.circular(r));

  if (pointsUp) {
    path.lineTo(ax - hw - fillet, top);
    path.quadraticBezierTo(ax - hw * 0.65, top, ax - hw * 0.38, top - arrowHeight * 0.36);
    path.lineTo(ax - tipR, top - arrowHeight + tipR * 1.15);
    path.quadraticBezierTo(ax, top - arrowHeight, ax + tipR, top - arrowHeight + tipR * 1.15);
    path.lineTo(ax + hw * 0.38, top - arrowHeight * 0.36);
    path.quadraticBezierTo(ax + hw * 0.65, top, ax + hw + fillet, top);
  }

  path.lineTo(w - r, top);
  path.arcToPoint(Offset(w, top + r), radius: Radius.circular(r));
  path.lineTo(w, bottom - r);
  path.arcToPoint(Offset(w - r, bottom), radius: Radius.circular(r));

  if (!pointsUp) {
    path.lineTo(ax + hw + fillet, bottom);
    path.quadraticBezierTo(ax + hw * 0.65, bottom, ax + hw * 0.38, bottom + arrowHeight * 0.36);
    path.lineTo(ax + tipR, bottom + arrowHeight - tipR * 1.15);
    path.quadraticBezierTo(ax, bottom + arrowHeight, ax - tipR, bottom + arrowHeight - tipR * 1.15);
    path.lineTo(ax - hw * 0.38, bottom + arrowHeight * 0.36);
    path.quadraticBezierTo(ax - hw * 0.65, bottom, ax - hw - fillet, bottom);
  }

  path.lineTo(r, bottom);
  path.arcToPoint(Offset(0, bottom - r), radius: Radius.circular(r));
  path.close();
  return path;
}

class _PopoverBubbleClipper extends CustomClipper<Path> {
  const _PopoverBubbleClipper({
    required this.radius,
    required this.arrowX,
    required this.arrowWidth,
    required this.arrowHeight,
    required this.pointsUp,
  });

  final double radius;
  final double arrowX;
  final double arrowWidth;
  final double arrowHeight;
  final bool pointsUp;

  @override
  Path getClip(Size size) => _buildPopoverPath(
        size,
        radius: radius,
        arrowX: arrowX,
        arrowWidth: arrowWidth,
        arrowHeight: arrowHeight,
        pointsUp: pointsUp,
      );

  @override
  bool shouldReclip(_PopoverBubbleClipper old) =>
      old.radius != radius ||
      old.arrowX != arrowX ||
      old.arrowWidth != arrowWidth ||
      old.arrowHeight != arrowHeight ||
      old.pointsUp != pointsUp;
}

class _PopoverShadowPainter extends CustomPainter {
  const _PopoverShadowPainter({
    required this.clipper,
    required this.shadowColor,
  });

  final _PopoverBubbleClipper clipper;
  final Color shadowColor;

  @override
  void paint(Canvas canvas, Size size) {
    final path = clipper.getClip(size);
    final contact = Paint()
      ..color = shadowColor.withValues(alpha: shadowColor.a * 0.5)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    final ambient = Paint()
      ..color = shadowColor
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 20);
    canvas.save();
    canvas.translate(0, 2);
    canvas.drawPath(path, contact);
    canvas.restore();
    canvas.save();
    canvas.translate(0, 12);
    canvas.drawPath(path, ambient);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PopoverShadowPainter old) =>
      old.shadowColor != shadowColor || old.clipper.shouldReclip(clipper);
}

class _PopoverBorderPainter extends CustomPainter {
  const _PopoverBorderPainter({
    required this.clipper,
    required this.borderColor,
    required this.strokeWidth,
  });

  final _PopoverBubbleClipper clipper;
  final Color borderColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final path = clipper.getClip(size);
    final paint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_PopoverBorderPainter old) =>
      old.borderColor != borderColor ||
      old.strokeWidth != strokeWidth ||
      old.clipper.shouldReclip(clipper);
}

/// Bottom sheet for phones: glass panel with a grab handle.
Future<T?> showOUSheet<T>(BuildContext context, {required WidgetBuilder builder}) {
  final c = context.or.colors;
  return showModalBottomSheet<T>(
    constraints: const BoxConstraints(maxWidth: 540),
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: c.scrim,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(ORSpace.sm),
        child: ORGlass(
          elevated: true,
          borderRadius: BorderRadius.circular(ORRadius.xl + 4),
          padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.sm, ORSpace.lg, ORSpace.lg),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: Container(
                width: 36,
                height: 5,
                margin: const EdgeInsets.only(bottom: ORSpace.md),
                decoration: BoxDecoration(color: c.border, borderRadius: BorderRadius.circular(3)),
              ),
            ),
            Flexible(child: Builder(builder: builder)),
          ]),
        ),
      ),
    ),
  );
}
