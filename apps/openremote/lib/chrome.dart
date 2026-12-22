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

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';

import 'dialogs.dart';
import 'notifications_window.dart';
import 'permissions.dart';
import 'second_display.dart';
import 'state.dart';
import 'strings.dart';

/// Desktop toolbar actions shared by every page: update (when available),
/// wireless display, notifications, account and the app menu.
class ToolbarActions extends StatelessWidget {
  const ToolbarActions({super.key, this.inTitleBar = false});

  /// Windows immersive mode shows these once, in the window title bar; page
  /// top bars then leave them out.
  final bool inTitleBar;

  @override
  Widget build(BuildContext context) {
    if (ORWindowChrome.captionButtons && !inTitleBar) {
      return const SizedBox.shrink();
    }
    final s = S.of(context);
    final c = context.or.colors;
    final g = AppScope.of(context);
    const size = 36.0;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (g.updateAvailable)
        ORGlassBarButton(
          label: s.checkUpdate,
          symbol: 'arrow.up.circle',
          onPressed: () => showUpdateDialog(context),
          fallback: Tooltip(
            message: s.checkUpdate,
            child: ORPressable(
              onTap: () => showUpdateDialog(context),
              semanticLabel: s.checkUpdate,
              builder: (context, st) => SizedBox(
                width: size,
                height: size,
                child: Center(
                  child: AnimatedContainer(
                    duration: ORMotion.fast,
                    width: ORIcons.toolbarSize + 2,
                    height: ORIcons.toolbarSize + 2,
                    decoration: BoxDecoration(
                      color: st.hovered ? Color.lerp(c.online, Colors.black, 0.08) : c.online,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(ORIcons.update, size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      if (ORRemote.supported && (g.loggedIn || !g.supportsLan))
        ListenableBuilder(
          listenable: g.secondDisplay,
          builder: (context, _) => _WirelessDisplayToolbarButton(
            size: size,
            active: g.secondDisplay.phase == SecondDisplayPhase.connected,
          ),
        ),
      if (g.loggedIn || !g.supportsLan) Builder(
        builder: (anchor) {
          final unread = g.unreadNotificationCount;
          final c = anchor.or.colors;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              ORGlassBarButton.icon('bell',
                ORIconButton(
                  icon: ORIcons.notifications,
                  tooltip: s.notifications,
                  size: size,
                  iconSize: ORIcons.toolbarSize,
                  onPressed: () => unawaited(openMessageCenter(anchor)),
                ),
              ),
              if (unread > 0)
                Positioned(
                  right: 5,
                  top: 5,
                  child: IgnorePointer(
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: c.danger,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      Builder(
        builder: (anchor) => ORGlassBarButton.icon('person.crop.circle',
          ORIconButton(
            icon: ORIcons.account,
            tooltip: s.account,
            size: size,
            iconSize: ORIcons.toolbarSize,
            onPressed: () => showAccountPopover(anchor),
          ),
        ),
      ),
      Builder(
        builder: (anchor) => ORGlassBarButton.icon('line.3.horizontal',
          ORIconButton(
            icon: ORIcons.menu,
            tooltip: s.menu,
            size: size,
            iconSize: ORIcons.toolbarSize,
            onPressed: () => showAppMenu(anchor),
          ),
        ),
      ),
    ]);
  }
}

class _WirelessDisplayToolbarButton extends StatelessWidget {
  const _WirelessDisplayToolbarButton({
    required this.size,
    required this.active,
  });

  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final label = S.of(context).wireless;
    final c = context.or.colors;
    return Tooltip(
      message: label,
      child: ORPressable(
        onTap: () => showWirelessDisplayPopover(context),
        semanticLabel: label,
        selected: active,
        builder: (context, interaction) => AnimatedContainer(
          width: size,
          height: size,
          duration: ORMotion.fast,
          decoration: BoxDecoration(
            color: active
                ? c.accentSoft
                : interaction.pressed
                ? c.pressed
                : interaction.hovered
                ? c.hover
                : Colors.transparent,
            borderRadius: BorderRadius.circular(ORRadius.md),
          ),
          alignment: Alignment.center,
          child: CustomPaint(
            key: ValueKey(
              active ? 'wireless-display-active' : 'wireless-display-idle',
            ),
            size: const Size.square(ORIcons.toolbarSize),
            painter: _WirelessDisplayGlyph(
              active: active,
              color: active ? c.accent : c.textSecondary,
              highlight: c.onAccent,
            ),
          ),
        ),
      ),
    );
  }
}

/// Two offset display panels, with a filled front panel while connected.
class _WirelessDisplayGlyph extends CustomPainter {
  const _WirelessDisplayGlyph({
    required this.active,
    required this.color,
    required this.highlight,
  });

  final bool active;
  final Color color, highlight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 20, size.height / 20);
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.25;
    final rear = Path()
      ..moveTo(5.2, 4.3)
      ..quadraticBezierTo(5.5, 2.4, 7.5, 2.4)
      ..lineTo(16.8, 2.4)
      ..quadraticBezierTo(19, 2.4, 19, 4.6)
      ..lineTo(19, 10.7)
      ..quadraticBezierTo(19, 12.6, 17.8, 13.1);
    canvas.drawPath(rear, outline);
    const front = RRect.fromLTRBXY(1.2, 6.5, 15.8, 17.4, 2.25, 2.25);
    if (active) {
      canvas.drawRRect(front, Paint()..color = color);
      canvas.drawLine(
        const Offset(4.4, 9.7),
        const Offset(11.4, 9.7),
        Paint()
          ..color = highlight.withValues(alpha: 0.73)
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.2,
      );
    } else {
      canvas.drawRRect(front, outline);
    }
  }

  @override
  bool shouldRepaint(_WirelessDisplayGlyph old) =>
      old.active != active || old.color != color || old.highlight != highlight;
}

/// "无线副屏": extend this computer to a phone/tablet.
void showWirelessDisplayPopover(BuildContext anchor) {
  showOUPopover<void>(anchor, builder: (context) => const _WirelessDisplay());
}

class _WirelessDisplay extends StatefulWidget {
  const _WirelessDisplay();

  @override
  State<_WirelessDisplay> createState() => _WirelessDisplayState();
}

class _WirelessDisplayState extends State<_WirelessDisplay> {
  bool _othersOpen = false;
  bool _refreshing = false;
  bool _openingDisplaySettings = false;
  bool _displaySettingsError = false;
  bool _openingPermissionGuide = false;

  void _openPermissionGuideIfNeeded(
    BuildContext context,
    SecondDisplay display,
    String error,
  ) {
    if (_openingPermissionGuide) return;
    _openingPermissionGuide = true;
    final kind = error == 'permission-screen'
        ? HostPermissionKind.screen
        : HostPermissionKind.input;
    final reason = secondDisplayError(S.of(context), error);
    final navigator = Navigator.of(context, rootNavigator: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      display.clearHostError();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
      final hostContext = navigator.overlay?.context;
      if (hostContext != null && hostContext.mounted) {
        unawaited(
          showPermissionGuideDialog(
            hostContext,
            kind: kind,
            reason: reason,
          ),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshDevices(AppScope.of(context)));
    });
  }

  Future<void> _refreshDevices(AppState state) async {
    if (_refreshing || state.client.session == null) return;
    setState(() => _refreshing = true);
    try {
      await state.refreshDevices();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openDisplaySettings() async {
    setState(() {
      _openingDisplaySettings = true;
      _displaySettingsError = false;
    });
    final opened = await ORRemote.openDisplaySettings();
    if (!mounted) return;
    if (opened && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _openingDisplaySettings = false;
      _displaySettingsError = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final display = state.secondDisplay;
    return ListenableBuilder(
      listenable: display,
      builder: (context, _) => _buildDisplay(context, state, display),
    );
  }

  Widget _buildDisplay(
    BuildContext context,
    AppState state,
    SecondDisplay display,
  ) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final phones = state.devices.where(
      (device) => device.platform.isMobile && device.remote != null,
    );
    final available = phones.where(
      (device) => device.id != display.targetId && device.remote!.displayReady,
    );
    final others = phones.where(
      (device) => device.id != display.targetId && !device.remote!.displayReady,
    );
    final phase = display.phase;
    final idle = phase == null;
    final status = switch (phase) {
      SecondDisplayPhase.connecting => s.secondDisplayConnecting,
      SecondDisplayPhase.connected => s.secondDisplayConnected,
      SecondDisplayPhase.disconnecting => s.secondDisplayDisconnecting,
      null => '',
    };

    String qualityLabel(SecondDisplayQuality value) => switch (value) {
      SecondDisplayQuality.high => s.secondDisplayHigh,
      SecondDisplayQuality.balanced => s.secondDisplayBalanced,
      SecondDisplayQuality.smooth => s.smooth,
    };
    String resolutionLabel((int, int) value) => display.portrait
        ? '${value.$2} × ${value.$1}'
        : '${value.$1} × ${value.$2}';

    List<ORMenuEntry> options<T extends Object>(
      Iterable<T> values,
      T current,
      String Function(T) label,
      ValueChanged<T>? onChanged,
    ) => [
      for (final value in values)
        ORMenuItem(
          label: label(value),
          checked: current == value,
          enabled: onChanged != null,
          onTap: onChanged == null ? null : () => onChanged(value),
        ),
    ];

    final deviceSettings = <ORMenuEntry>[
      ORMenuItem(
        label: s.resolution,
        children: options<(int, int)>(
          secondDisplayResolutions,
          display.resolution,
          resolutionLabel,
          idle ? (value) => setState(() => display.resolution = value) : null,
        ),
      ),
      ORMenuItem(
        label: s.secondDisplayOrientation,
        children: options<bool>(
          const [false, true],
          display.portrait,
          (value) => value ? s.secondDisplayPortrait : s.secondDisplayLandscape,
          idle ? (value) => setState(() => display.portrait = value) : null,
        ),
      ),
      ORMenuItem(
        label: s.quality,
        children: options<SecondDisplayQuality>(
          SecondDisplayQuality.values,
          display.quality,
          qualityLabel,
          idle ? (value) => setState(() => display.quality = value) : null,
        ),
      ),
      if (phase != null) ...[
        const ORMenuDivider(),
        ORMenuItem(
          label: s.viewOnly,
          icon: AppIcons.visibility,
          checked: display.hostViewOnly,
          enabled: display.canSetHostViewOnly,
          onTap: () =>
              unawaited(display.setHostViewOnly(!display.hostViewOnly)),
        ),
        ORMenuItem(
          label: s.secondDisplayDisconnect,
          enabled: phase != SecondDisplayPhase.disconnecting,
          destructive: true,
          onTap: () => unawaited(display.disconnect()),
        ),
      ],
    ];
    Widget deviceRow(
      String id,
      String name,
      ORDevicePlatform? platform, {
      String? detail,
      VoidCallback? onConnect,
      bool canShowSettings = false,
    }) {
      Widget row({VoidCallback? showSettings, bool expanded = false}) {
        final hasSecondarySettings = onConnect != null && showSettings != null;
        final button = ORPressable(
          onTap: onConnect == null
              ? showSettings
              : () {
                  if (expanded) showSettings?.call();
                  onConnect();
                },
          onLongPress: hasSecondarySettings ? showSettings : null,
          semanticLabel: showSettings != null && onConnect == null
              ? s.secondDisplayDeviceSettings(name)
              : name,
          selected: expanded,
          builder: (context, interaction) => Container(
            color: expanded
                ? c.selected
                : interaction.hovered
                ? c.hover
                : null,
            padding: const EdgeInsets.symmetric(
              horizontal: ORSpace.lg,
              vertical: ORSpace.sm,
            ),
            child: Row(
              children: [
                if (platform != null) ...[
                  ORPlatformIcon(
                    platform: platform,
                    size: 24,
                    muted: onConnect == null && detail == null,
                  ),
                  const SizedBox(width: ORSpace.md),
                ],
                Expanded(
                  child: Text(
                    name,
                    style: t.body,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(width: ORSpace.sm),
                  Text(
                    detail,
                    style: t.label.copyWith(
                      color: phase == SecondDisplayPhase.connected
                          ? c.accent
                          : c.textSecondary,
                    ),
                  ),
                ],
                if (showSettings != null && onConnect == null) ...[
                  const SizedBox(width: ORSpace.sm),
                  Icon(ORIcons.chevronRight, size: 14, color: c.textSecondary),
                ],
              ],
            ),
          ),
        );
        // Before connection, the primary action starts the display. Keep the
        // settings available as the device row's context action.
        return hasSecondarySettings
            ? GestureDetector(onSecondaryTap: showSettings, child: button)
            : button;
      }

      if (!canShowSettings) {
        return KeyedSubtree(key: ValueKey(id), child: row());
      }
      return _WirelessDisplaySubmenu(
        key: ValueKey(id),
        entries: deviceSettings,
        builder: (open, toggle) => row(showSettings: toggle, expanded: open),
      );
    }

    return ORPopoverCard(
      width: 350,
      padding: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (MediaQuery.sizeOf(context).height - 80).clamp(
            200.0,
            560.0,
          ),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(ORSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.wireless, style: t.headline),
                    const SizedBox(height: ORSpace.xs),
                    Text(s.wirelessHint, style: t.label),
                  ],
                ),
              ),
              const ORDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  ORSpace.lg,
                  ORSpace.sm,
                  ORSpace.lg,
                  ORSpace.xs,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(s.connectable, style: t.bodyStrong)),
                    if (_refreshing)
                      SizedBox.square(
                        dimension: 26,
                        child: Center(
                          child: SizedBox.square(
                            dimension: 16,
                            child: ORLoading(
                              semanticsLabel: s.refresh,
                              strokeWidth: 1.6,
                              color: c.textTertiary,
                            ),
                          ),
                        ),
                      )
                    else
                      ORIconButton(
                        size: 26,
                        icon: AppIcons.refresh,
                        tooltip: s.refresh,
                        onPressed: state.client.session != null
                            ? () => unawaited(_refreshDevices(state))
                            : null,
                      ),
                  ],
                ),
              ),
              if (phase != null)
                deviceRow(
                  display.targetId ?? '',
                  display.targetName ?? '',
                  phones
                      .where((d) => d.id == display.targetId)
                      .firstOrNull
                      ?.platform,
                  detail: status,
                  canShowSettings: true,
                ),
              if (available.isEmpty && idle && !_refreshing)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    ORSpace.lg,
                    0,
                    ORSpace.lg,
                    ORSpace.md,
                  ),
                  child: Text(s.secondDisplayEmpty, style: t.label),
                ),
              for (final device in available)
                deviceRow(
                  device.id,
                  device.name,
                  device.platform,
                  canShowSettings: idle,
                  onConnect: idle
                      ? () => unawaited(display.connect(device.remote!))
                      : null,
                ),
              if (others.isNotEmpty) ...[
                const ORDivider(),
                ORPressable(
                  onTap: () => setState(() => _othersOpen = !_othersOpen),
                  builder: (context, _) => Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ORSpace.lg,
                      vertical: ORSpace.sm,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(s.otherDevices, style: t.bodyStrong),
                        ),
                        AnimatedRotation(
                          duration: ORMotion.normal,
                          curve: ORMotion.standard,
                          turns: _othersOpen ? 0.25 : 0,
                          child: Icon(
                            ORIcons.chevronRight,
                            size: 14,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                AnimatedCrossFade(
                  duration: ORMotion.normal,
                  sizeCurve: ORMotion.standard,
                  crossFadeState: _othersOpen
                      ? CrossFadeState.showSecond
                      : CrossFadeState.showFirst,
                  firstChild: const SizedBox(width: double.infinity),
                  secondChild: Column(
                    children: [
                      for (final device in others)
                        deviceRow(device.id, device.name, device.platform),
                    ],
                  ),
                ),
              ],
              const ORDivider(),
              ORPressable(
                onTap: _openingDisplaySettings ? null : _openDisplaySettings,
                semanticLabel: s.layoutDirection,
                builder: (context, interaction) => Container(
                  color: interaction.hovered ? c.hover : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: ORSpace.lg,
                    vertical: ORSpace.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(s.layoutDirection, style: t.body)),
                      Icon(
                        AppIcons.openInNew,
                        size: 16,
                        color: c.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
              if (_displaySettingsError)
                Padding(
                  padding: const EdgeInsets.all(ORSpace.lg),
                  child: Text(
                    s.secondDisplaySettingsUnavailable,
                    style: t.label,
                  ),
                ),
              if (display.hostError case final error?)
                if (error == 'permission-screen' || error == 'permission-input')
                  Builder(
                    builder: (ctx) {
                      _openPermissionGuideIfNeeded(ctx, display, error);
                      return const SizedBox.shrink();
                    },
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(ORSpace.lg),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded, size: 18, color: c.danger),
                        const SizedBox(width: ORSpace.xs),
                        Expanded(
                          child: Text(
                            secondDisplayError(s, error),
                            style: t.label.copyWith(color: c.danger),
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Places the first panel beside its parent row and lets the design system
/// open further levels within the remaining window space.
class _WirelessDisplaySubmenu extends StatefulWidget {
  const _WirelessDisplaySubmenu({
    super.key,
    required this.entries,
    required this.builder,
  });

  final List<ORMenuEntry> entries;
  final Widget Function(bool open, VoidCallback toggle) builder;

  @override
  State<_WirelessDisplaySubmenu> createState() =>
      _WirelessDisplaySubmenuState();
}

class _WirelessDisplaySubmenuState extends State<_WirelessDisplaySubmenu> {
  final _controller = MenuController();

  void _toggle() {
    if (_controller.isOpen) {
      _controller.close();
    } else {
      _controller.open();
    }
  }

  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: _controller,
    builder: (context, controller, _) =>
        widget.builder(controller.isOpen, _toggle),
    overlayBuilder: (context, info) {
      const margin = 8.0;
      const gap = 4.0;
      const menuWidth = 172.0;
      const choicesWidth = 184.0;
      final size = info.overlaySize;
      if (size.width <= margin * 2 || size.height <= margin * 2) {
        return const SizedBox.shrink();
      }
      final anchor = info.anchorRect;
      final left = anchor.left - gap - margin;
      final right = size.width - anchor.right - gap - margin;
      final hasChoices = widget.entries.any(
        (entry) => entry is ORMenuItem && entry.hasSubmenu,
      );
      final preferredWidth = menuWidth + (hasChoices ? choicesWidth + gap : 0);
      final opensLeft = right < preferredWidth && left > right;
      final width = math
          .max(menuWidth, opensLeft ? left : right)
          .clamp(0.0, size.width - margin * 2)
          .toDouble();
      final x = (opensLeft ? anchor.left - gap - width : anchor.right + gap)
          .clamp(margin, size.width - margin - width)
          .toDouble();
      final y = anchor.top
          .clamp(margin, math.max(margin, size.height - 170))
          .toDouble();
      return Stack(
        children: [
          Positioned(
            top: y,
            left: x,
            width: width,
            child: TapRegion(
              groupId: info.tapRegionGroupId,
              child: ORCascadingMenu(
                entries: widget.entries,
                width: menuWidth,
                submenuWidth: choicesWidth,
                maxHeight: size.height - y - margin,
                submenuOnLeft: opensLeft,
                backLabel: S.of(context).back,
              ),
            ),
          ),
        ],
      );
    },
  );
}


/// Clip the actual Flutter surface, including dialogs and session overlays.
/// GTK paints the matching shadow outside the view.
Widget desktopSurface(Widget child) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return child;
  return ListenableBuilder(
    listenable: Listenable.merge([
      OpenRemoteNative.maximized,
      OpenRemoteNative.fullScreen,
    ]),
    builder: (context, content) {
      if (OpenRemoteNative.maximized.value || OpenRemoteNative.fullScreen.value) {
        return content!;
      }
      return ClipRRect(borderRadius: BorderRadius.circular(12), child: content);
    },
    child: child,
  );
}
