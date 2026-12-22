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

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../foundation/icons.dart';
import '../foundation/metrics.dart';
import '../foundation/tokens.dart';
import 'buttons.dart';

/// Installed above the navigator only when the iOS plugin registered its factory.
class ORGlassBarScope extends InheritedWidget {
  const ORGlassBarScope({super.key, required super.child});

  static bool enabled(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ORGlassBarScope>() != null;

  @override
  bool updateShouldNotify(ORGlassBarScope oldWidget) => false;
}

/// The original control remains responsible for all non-glass platforms.
class ORGlassBarButton extends StatelessWidget {
  const ORGlassBarButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.fallback,
    this.symbol,
    this.prominent = false,
    this.selected = false,
  });

  final String label;
  final String? symbol;
  final VoidCallback? onPressed;
  final Widget fallback;
  final bool prominent;
  final bool selected;

  factory ORGlassBarButton.icon(String symbol, ORIconButton button) =>
      ORGlassBarButton(
        label: button.tooltip,
        symbol: symbol,
        onPressed: button.onPressed,
        selected: button.selected,
        fallback: button,
      );

  factory ORGlassBarButton.action(ORButton button) => ORGlassBarButton(
    label: button.label,
    onPressed: button.onPressed,
    prominent: button.variant == ORButtonVariant.primary,
    fallback: button,
  );

  factory ORGlassBarButton.materialIcon(String symbol, IconButton button) =>
      ORGlassBarButton(
        label: button.tooltip!,
        symbol: symbol,
        onPressed: button.onPressed,
        fallback: button,
      );

  factory ORGlassBarButton.text(String label, VoidCallback? onPressed) =>
      ORGlassBarButton(
        label: label,
        onPressed: onPressed,
        fallback: TextButton(onPressed: onPressed, child: Text(label)),
      );

  // Center the 44pt leading control with the same page-edge clearance on both ends.
  static const _target = 44.0;

  static double _edge(BuildContext context) => ORMetrics.of(context).pagePadding;

  static double? leadingWidth(BuildContext context) =>
      ORGlassBarScope.enabled(context) ? _target + 2 * _edge(context) : null;

  /// Align a variable-width leading action (e.g. Cancel in file selection).
  static Widget leadingAction(BuildContext context, Widget action) {
    if (!ORGlassBarScope.enabled(context)) return action;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: _edge(context)),
      child: Align(alignment: AlignmentDirectional.centerStart, child: action),
    );
  }

  /// Align trailing actions with the page horizontal inset and give the glass room on press.
  static EdgeInsetsGeometry? actionsPadding(BuildContext context) =>
      ORGlassBarScope.enabled(context)
          ? EdgeInsetsDirectional.only(end: _edge(context))
          : null;

  /// Leave AppBar's implied leading control in charge on older systems.
  static Widget? leading(BuildContext context) {
    if (!ORGlassBarScope.enabled(context)) return null;
    final route = ModalRoute.of(context);
    if (route == null || !route.impliesAppBarDismissal) return null;
    final close = route is PageRoute && route.fullscreenDialog;
    final labels = MaterialLocalizations.of(context);
    return ORGlassBarButton(
      label: close ? labels.closeButtonTooltip : labels.backButtonTooltip,
      symbol: close ? 'xmark' : 'chevron.backward',
      onPressed: () => Navigator.of(context).maybePop(),
      fallback: const BackButton(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!ORGlassBarScope.enabled(context)) return fallback;
    var width = _target;
    if (symbol == null) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: const TextStyle(fontSize: 17)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      width = (painter.width + 28).clamp(
        _target,
        MediaQuery.sizeOf(context).width * 0.44,
      );
      painter.dispose();
    }
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox(
        width: width,
        height: _target,
        child: _NativeButton(
          onPressed: onPressed,
          properties: {
            'label': label,
            'symbol': symbol,
            'enabled': onPressed != null,
            'dark': Theme.of(context).brightness == Brightness.dark,
            'prominent': prominent,
            'selected': selected,
          },
        ),
      ),
    );
  }
}

class _NativeButton extends StatefulWidget {
  const _NativeButton({required this.properties, required this.onPressed});

  final Map<String, Object?> properties;
  final VoidCallback? onPressed;

  @override
  State<_NativeButton> createState() => _NativeButtonState();
}

class _NativeButtonState extends State<_NativeButton> {
  static const _type = 'openremote_native/bar_button';
  MethodChannel? _channel;
  Map<String, Object?>? _createdParams;
  Animation<double>? _secondaryAnimation;

  bool get _coveredByTransition {
    final animation = _secondaryAnimation;
    return animation != null && animation.status != AnimationStatus.dismissed;
  }

  void _onSecondaryStatus(AnimationStatus status) {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ModalRoute.of(context)?.secondaryAnimation;
    if (next == _secondaryAnimation) return;
    _secondaryAnimation?.removeStatusListener(_onSecondaryStatus);
    _secondaryAnimation = next;
    _secondaryAnimation?.addStatusListener(_onSecondaryStatus);
  }

  void _created(int id) {
    if (!mounted) return;
    _channel = MethodChannel('$_type/$id')
      ..setMethodCallHandler((call) async {
        if (mounted && call.method == 'press') widget.onPressed?.call();
      });
    // The action can be disabled while UIKit is still creating the view.
    if (!mapEquals(_createdParams, widget.properties)) _update();
  }

  void _update() => _channel?.invokeMethod<void>('update', widget.properties);

  @override
  void didUpdateWidget(_NativeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.properties, widget.properties)) _update();
  }

  @override
  void dispose() {
    _secondaryAnimation?.removeStatusListener(_onSecondaryStatus);
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  static IconData? _fallbackIcon(String? symbol) => switch (symbol) {
    'chevron.backward' => AppIcons.backIos,
    'xmark' => AppIcons.close,
    'ellipsis' => AppIcons.moreHoriz,
    'qrcode.viewfinder' => AppIcons.qrScan,
    'plus' => AppIcons.add,
    'arrow.clockwise' => AppIcons.refresh,
    'magnifyingglass' => AppIcons.search,
    'bell' => AppIcons.notifications,
    'person.crop.circle' => AppIcons.accountCircle,
    'line.3.horizontal' => AppIcons.menu,
    _ => null,
  };

  Widget _transitionStandIn() {
    final dark = widget.properties['dark'] == true;
    final prominent = widget.properties['prominent'] == true;
    final enabled = widget.properties['enabled'] == true;
    final label = widget.properties['label'] as String? ?? '';
    final symbol = widget.properties['symbol'] as String?;
    final icon = _fallbackIcon(symbol);
    final fill = prominent
        ? Theme.of(context).colorScheme.primary
        : dark
        ? const Color(0xE6282A2F)
        : const Color(0xF5FFFFFF);
    final border = dark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.06);
    final fg = prominent
        ? Colors.white
        : dark
        ? Colors.white
        : const Color(0xFF1C1C1E);
    return Opacity(
      opacity: enabled ? 1.0 : OROpacity.disabled,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: border, width: 0.5),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          child: icon != null
              ? Icon(icon, size: 20, color: fg)
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.2,
                      fontWeight: FontWeight.w400,
                      color: fg,
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // When another route slides over this route, drop the covered header's
    // UiKitView so Flutter iOS does not merge a top bar button with the bottom
    // UITabBar into a full-screen overlay that occludes the incoming page body.
    if (_coveredByTransition) {
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _createdParams = null;
      return _transitionStandIn();
    }
    _createdParams ??= widget.properties;
    return UiKitView(
      viewType: _type,
      creationParams: _createdParams,
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: _created,
    );
  }
}
