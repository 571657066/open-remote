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

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

import '../../strings.dart';
import 'session_chrome.dart';
import 'network_overlay.dart';
import 'remote_models.dart';

class SessionToolbar extends StatelessWidget {
  const SessionToolbar({
    super.key,
    required this.device,
    required this.leading,
    this.leadingWidget,
    required this.trailing,
    required this.tabs,
    this.signal,
    this.more,
    required this.microphone,
    required this.menuOpen,
    required this.onCenter,
    required this.onSecurity,
    required this.warning,
    required this.security,
    this.controlsReady = true,
    this.opaqueVideo = false,
    this.height = 46,
    this.actions = const [],
  });
  final String device;
  final double leading;
  final Widget? leadingWidget;
  final Widget? trailing, microphone;
  final Widget Function(bool) tabs;
  final Widget Function(bool)? signal;
  final Widget? more;
  final List<Widget> actions;
  final bool menuOpen, controlsReady, opaqueVideo;
  final double height;
  final VoidCallback? onCenter;
  final ValueChanged<BuildContext> onSecurity;
  final bool Function() warning;
  final Listenable security;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors, t = context.or.text, s = S.of(context);
    final slim = height <= 36;
    final nativeBackdrop = context.or.platform.nativeBackdrop;
    return ORGlass(
      effect: nativeBackdrop ? null : (opaqueVideo ? ORMaterialEffect.flat : null),
      bottomEdgeOnly: true,
      child: ORWindowDragArea(
        header: true,
        child: SizedBox(
          height: height,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final w = bounds.maxWidth;
              final compact = w < 760;
              final iconOnly = slim || w < 620;
              final overflow = w < 560 && more != null;
              final labelWidth = (w - (slim ? 520 : 900)).clamp(48.0, 160.0).toDouble();
              return Row(
                children: [
                  if (leadingWidget != null) ...[
                    const SizedBox(width: 10),
                    leadingWidget!,
                    const SizedBox(width: 4),
                  ] else
                    SizedBox(width: leading > 0 ? leading + 4 : ORSpace.sm),
                  ListenableBuilder(
                    listenable: security,
                    builder: (context, _) => Builder(
                      builder: (anchor) => Tooltip(
                        message: device,
                        child: SessionTab(
                          label: device,
                          selected: false,
                          slim: slim,
                          maxLabelWidth: labelWidth,
                          trailing: SessionBarChip(
                            slim: slim,
                            onTap: !controlsReady
                                ? null
                                : () => onSecurity(anchor),
                            child: Icon(
                              AppIcons.securityWarning,
                              size: slim ? 14 : 16,
                              color: !controlsReady
                                  ? c.textTertiary
                                  : warning()
                                  ? c.warning
                                  : c.online,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(child: tabs(compact)),
                        if (signal != null) ...[
                          SizedBox(width: slim ? ORSpace.xs : ORSpace.sm),
                          signal!(compact),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(width: slim ? ORSpace.xs : ORSpace.sm),
                  if (w >= 640) ?microphone,
                  const SizedBox(width: ORSpace.xs),
                  Tooltip(
                    message: s.controlCenter,
                    child: ORPressable(
                      onTap: onCenter,
                      semanticLabel: s.controlCenter,
                      builder: (context, st) => AnimatedContainer(
                        duration: ORMotion.fast,
                        padding: EdgeInsets.symmetric(
                          horizontal: slim ? 7 : ORSpace.md,
                          vertical: slim ? 4 : 6,
                        ),
                        decoration: BoxDecoration(
                          color: !st.enabled
                              ? Colors.transparent
                              : menuOpen || st.hovered
                              ? c.pressed
                              : c.hover,
                          borderRadius: BorderRadius.circular(slim ? ORRadius.sm : ORRadius.md),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              AppIcons.dns,
                              size: slim ? 15 : 16,
                              color: st.enabled
                                  ? c.textPrimary
                                  : c.textTertiary,
                            ),
                            if (!iconOnly) ...[
                              const SizedBox(width: 6),
                              Text(
                                s.controlCenter,
                                style: t.label.copyWith(
                                  color: st.enabled
                                      ? c.textPrimary
                                      : c.textTertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (overflow) more! else ...actions,
                  SizedBox(width: slim ? ORSpace.xs : ORSpace.md),
                  if (trailing != null &&
                      ORWindowChrome.linuxButtons == null) ...[
                    Container(width: 1, height: slim ? 14 : 20, color: c.divider),
                    SizedBox(width: slim ? ORSpace.xs : ORSpace.sm),
                    trailing!,
                    SizedBox(width: slim ? ORSpace.xs : ORSpace.sm),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class SessionSignal extends StatelessWidget {
  const SessionSignal({
    super.key,
    required this.stats,
    required this.isLive,
    required this.since,
    required this.compact,
    required this.onTap,
    this.slim = false,
  });
  final RemoteStats stats;
  final DateTime since;
  final bool isLive, compact, slim;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.or.colors, t = context.or.text;
    return SessionBarChip(
      slim: slim,
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            AppIcons.signal,
            size: slim ? 14 : 16,
            color: sessionSignalColor(c, stats, isLive: isLive),
          ),
          if (!compact) ...[
            const SizedBox(width: ORSpace.xs),
            ORElapsedText(
              since: !isLive ? since : stats.since ?? since,
              style: t.mono.copyWith(color: c.textSecondary, fontSize: slim ? 11 : 12),
            ),
          ],
        ],
      ),
    );
  }
}

class SessionTabStrip extends StatefulWidget {
  const SessionTabStrip({super.key, required this.child});
  final Widget child;
  @override
  State<SessionTabStrip> createState() => _StripState();
}

class _StripState extends State<SessionTabStrip> {
  final scroll = ScrollController();
  bool left = false, right = false;
  void refresh() {
    if (!mounted || !scroll.hasClients) return;
    final p = scroll.position;
    if (!p.hasContentDimensions) return;
    final l = p.extentBefore > 0.5, r = p.extentAfter > 0.5;
    if (l != left || r != right) {
      setState(() {
        left = l;
        right = r;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    scroll.addListener(refresh);
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  Widget arrow(bool back) => Positioned(
    left: back ? 0 : null,
    right: back ? null : 0,
    top: 0,
    bottom: 0,
    child: GestureDetector(
      onTap: () {
        final p = scroll.position;
        scroll.animateTo(
          (p.pixels + (back ? -1 : 1) * p.viewportDimension * 0.65).clamp(
            0.0,
            p.maxScrollExtent,
          ),
          duration: ORMotion.fast,
          curve: Curves.easeOut,
        );
      },
      child: Container(
        width: 22,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: back ? Alignment.centerLeft : Alignment.centerRight,
            end: back ? Alignment.centerRight : Alignment.centerLeft,
            colors: [
              context.or.colors.surface,
              context.or.colors.surface.withValues(alpha: 0),
            ],
          ),
        ),
        child: Icon(
          back ? AppIcons.chevronLeft : AppIcons.chevronRight,
          size: 16,
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
          return false;
        },
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent &&
                    event.scrollDelta.dx == 0 &&
                    scroll.hasClients) {
                  GestureBinding.instance.pointerSignalResolver.register(
                    event,
                    (_) {
                      if (scroll.hasClients) {
                        scroll.position.pointerScroll(event.scrollDelta.dy);
                      }
                    },
                  );
                }
              },
              // Reserve pointer drags for tearing off and docking a tab.
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: const {PointerDeviceKind.trackpad}),
                child: SingleChildScrollView(
                  controller: scroll,
                  scrollDirection: Axis.horizontal,
                  child: widget.child,
                ),
              ),
            ),
            if (left) arrow(true),
            if (right) arrow(false),
          ],
        ),
      );
}
