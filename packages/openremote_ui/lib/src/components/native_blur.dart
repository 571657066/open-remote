// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// One floating panel rect that should receive an OS-native behind-overlay
/// Gaussian blur (e.g. macOS `NSVisualEffectView` placed between a native
/// `AppKitView` video surface and Flutter's overlay layer).
@immutable
class ORBlurPanel {
  const ORBlurPanel({
    required this.rect,
    required this.radius,
    this.opacity = 1.0,
  });

  final Rect rect;
  final double radius;
  final double opacity;

  Map<String, double> toMap() => {
        'x': rect.left,
        'y': rect.top,
        'width': rect.width,
        'height': rect.height,
        'radius': radius,
        'opacity': opacity,
      };

  bool closeTo(ORBlurPanel other) =>
      (rect.left - other.rect.left).abs() < 0.25 &&
      (rect.top - other.rect.top).abs() < 0.25 &&
      (rect.right - other.rect.right).abs() < 0.25 &&
      (rect.bottom - other.rect.bottom).abs() < 0.25 &&
      (radius - other.radius).abs() < 0.25 &&
      (opacity - other.opacity).abs() < 0.005;
}

/// Collects live [ORBlurPanel] regions within a window and flushes them in one
/// batched call per frame when geometry or opacity changes.
class ORNativeBlurController extends ChangeNotifier {
  ORNativeBlurController({required this.onPanels});

  final void Function(List<ORBlurPanel> panels) onPanels;

  final Map<Object, ORBlurPanel? Function()> _entries = {};
  List<ORBlurPanel> _lastSent = const [];
  bool _active = false;
  bool _scheduled = false;
  bool _disposed = false;

  /// True while a native platform view beneath Flutter overlays requires native
  /// blur backdrops instead of Flutter's [BackdropFilter].
  bool get active => _active;

  set active(bool value) {
    if (_disposed || _active == value) return;
    _active = value;
    notifyListeners();
    if (!_active) {
      _send(const []);
    } else {
      scheduleSync();
    }
  }

  void register(Object token, ORBlurPanel? Function() measure) {
    if (_disposed) return;
    _entries[token] = measure;
    scheduleSync();
  }

  void unregister(Object token) {
    if (_disposed) return;
    if (_entries.remove(token) != null) {
      scheduleSync();
    }
  }

  void scheduleSync() {
    if (_disposed || !_active || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _flush());
  }

  void _flush() {
    _scheduled = false;
    if (_disposed) return;
    if (!_active) {
      _send(const []);
      return;
    }
    final panels = <ORBlurPanel>[];
    for (final measure in _entries.values) {
      final panel = measure();
      if (panel != null &&
          panel.rect.isFinite &&
          panel.rect.width > 0.5 &&
          panel.rect.height > 0.5 &&
          panel.opacity > 0.01) {
        panels.add(panel);
      }
    }
    _send(panels);
  }

  void _send(List<ORBlurPanel> panels) {
    if (_samePanels(_lastSent, panels)) return;
    _lastSent = List.unmodifiable(panels);
    onPanels(_lastSent);
  }

  static bool _samePanels(List<ORBlurPanel> a, List<ORBlurPanel> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!a[i].closeTo(b[i])) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    if (_lastSent.isNotEmpty) {
      _lastSent = const [];
      onPanels(const []);
    }
    super.dispose();
  }
}

/// Exposes an [ORNativeBlurController] above the window's [Navigator] so both
/// in-tree overlays and modal popover routes share native blur tracking.
class ORNativeBlurScope extends InheritedNotifier<ORNativeBlurController> {
  const ORNativeBlurScope({
    super.key,
    required ORNativeBlurController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Whether floating panels in this subtree should register for native blur
  /// instead of painting a Flutter [BackdropFilter]. Subscribes to changes.
  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ORNativeBlurScope>()
          ?.notifier
          ?.active ==
      true;

  /// Returns the controller without registering a rebuild dependency.
  static ORNativeBlurController? maybeControllerOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<ORNativeBlurScope>()
          ?.notifier;
}

/// Animated backdrop opacity propagated by optical reveal/popover transitions
/// so native blur views fade in and out in lockstep with Flutter surfaces.
class ORBlurOpacityScope extends InheritedWidget {
  const ORBlurOpacityScope({
    super.key,
    required this.opacity,
    required super.child,
  });

  final double opacity;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ORBlurOpacityScope>()
          ?.opacity ??
      1.0;

  @override
  bool updateShouldNotify(ORBlurOpacityScope oldWidget) =>
      oldWidget.opacity != opacity;
}

/// Registers its transformed global bounding box with [ORNativeBlurScope]
/// whenever native blur is active.
class ORNativeBlurRegion extends StatefulWidget {
  const ORNativeBlurRegion({
    super.key,
    required this.borderRadius,
    required this.child,
    this.inset = EdgeInsets.zero,
    this.opacity,
  });

  final BorderRadius borderRadius;
  final EdgeInsets inset;
  final double? opacity;
  final Widget child;

  @override
  State<ORNativeBlurRegion> createState() => _ORNativeBlurRegionState();
}

class _ORNativeBlurRegionState extends State<ORNativeBlurRegion> {
  final _token = Object();
  final _boxKey = GlobalKey();
  ORNativeBlurController? _controller;
  double _effectiveOpacity = 1.0;

  double get _cornerRadius => math.max(
        math.max(widget.borderRadius.topLeft.x, widget.borderRadius.topRight.x),
        math.max(
          widget.borderRadius.bottomLeft.x,
          widget.borderRadius.bottomRight.x,
        ),
      );

  ORBlurPanel? _measure() {
    if (!mounted) return null;
    final box = _boxKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
      return null;
    }
    final local = widget.inset.deflateRect(Offset.zero & box.size);
    if (local.width <= 0 || local.height <= 0) return null;
    final transform = box.getTransformTo(null);
    final rect = MatrixUtils.transformRect(transform, local);
    if (!rect.isFinite || rect.isEmpty) return null;
    final scaleX = local.width > 0 ? rect.width / local.width : 1.0;
    final scaleY = local.height > 0 ? rect.height / local.height : 1.0;
    final scale = (scaleX + scaleY) * 0.5;
    return ORBlurPanel(
      rect: rect,
      radius: _cornerRadius * scale,
      opacity: _effectiveOpacity.clamp(0.0, 1.0),
    );
  }

  void _syncRegistration() {
    final active = _controller?.active == true;
    if (active) {
      _controller!.register(_token, _measure);
    } else {
      _controller?.unregister(_token);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextController = context
        .dependOnInheritedWidgetOfExactType<ORNativeBlurScope>()
        ?.notifier;
    if (_controller != nextController) {
      _controller?.unregister(_token);
      _controller = nextController;
    }
    _effectiveOpacity = widget.opacity ?? ORBlurOpacityScope.of(context);
    _syncRegistration();
  }

  @override
  void didUpdateWidget(ORNativeBlurRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _effectiveOpacity = widget.opacity ?? ORBlurOpacityScope.of(context);
    _syncRegistration();
  }

  @override
  void dispose() {
    _controller?.unregister(_token);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller?.active != true) return widget.child;
    return _ORBlurPaintObserver(
      key: _boxKey,
      onPaint: _controller!.scheduleSync,
      child: widget.child,
    );
  }
}

class _ORBlurPaintObserver extends SingleChildRenderObjectWidget {
  const _ORBlurPaintObserver({
    super.key,
    required this.onPaint,
    required super.child,
  });

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderORBlurPaintObserver(onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderORBlurPaintObserver renderObject,
  ) {
    renderObject.onPaint = onPaint;
  }
}

class _RenderORBlurPaintObserver extends RenderProxyBox {
  _RenderORBlurPaintObserver(this.onPaint);

  VoidCallback onPaint;

  @override
  void performLayout() {
    super.performLayout();
    onPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}
