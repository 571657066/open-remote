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

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'state.dart';
import 'strings.dart';

enum HostPermissionKind { screen, input, fullDisk }

typedef _HostPermissionStatus = ({
  bool screen,
  bool input,
  bool fullDisk,
  bool screenPending,
});

bool get _isMacOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Unified permission guidance dialog shared by incoming control, wireless
/// second display, keyboard shortcut settings and Settings › 安全.
///
/// Polls live status while open so Accessibility and Full Disk Access complete
/// in place and Screen Recording offers one-click relaunch once toggled on.
Future<void> showPermissionGuideDialog(
  BuildContext context, {
  required HostPermissionKind kind,
  String? title,
  String? reason,
  IconData? icon,
}) => showOUDialog<void>(
  context,
  builder: (_) => _PermissionGuideDialog(
    kind: kind,
    title: title,
    reason: reason,
    icon: icon,
  ),
);

final _permissionRefreshSignal = ValueNotifier<int>(0);

/// Unified multi-permission checklist modal used on first macOS launch/login
/// and from the main-window missing-permission banner.
Future<void> showHostPermissionsChecklistDialog(BuildContext context) async {
  await showOUDialog<void>(
    context,
    builder: (_) => const _HostPermissionsChecklistDialog(),
  );
  _permissionRefreshSignal.value++;
}

/// One-time post-login guidance on macOS when any host permission is missing.
/// Clicking "稍后" records the prompt so subsequent launches stay quiet while
/// [HostPermissionBanner] and Settings › 安全 remain available.
abstract final class MacPermissionGuide {
  static const _promptedKey = 'mac.hostPermissionsPrompted';
  static Future<void>? _active;

  static bool get supported =>
      _isMacOS &&
      ORRemote.supported &&
      !AppState.demoMode;

  static Future<void> onLogin(BuildContext context) {
    if (!supported) return Future.value();
    return _active ??= _offer(context).whenComplete(() {
      _active = null;
    });
  }

  static Future<void> _offer(BuildContext context) async {
    try {
      final store = await SharedPreferences.getInstance();
      if (store.getBool(_promptedKey) == true) return;
      final granted = await ORRemote.hostPermissions();
      if (granted.screen && granted.input && granted.fullDisk) return;
      await store.setBool(_promptedKey, true);
      if (!context.mounted) return;
      await showHostPermissionsChecklistDialog(context);
    } on Exception {
      // Storage or native channel failures should not block app startup.
    }
  }
}

Widget _grantedBadge(BuildContext context) {
  final c = context.or.colors;
  final s = S.of(context);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.check_circle_rounded, size: 16, color: c.online),
      const SizedBox(width: 4),
      Text(
        s.permissionGranted,
        style: context.or.text.label.copyWith(color: c.online),
      ),
    ],
  );
}

class _PermissionGuideDialog extends StatefulWidget {
  const _PermissionGuideDialog({
    required this.kind,
    this.title,
    this.reason,
    this.icon,
  });

  final HostPermissionKind kind;
  final String? title;
  final String? reason;
  final IconData? icon;

  @override
  State<_PermissionGuideDialog> createState() => _PermissionGuideDialogState();
}

class _PermissionGuideDialogState extends State<_PermissionGuideDialog>
    with WidgetsBindingObserver {
  _HostPermissionStatus? _granted;
  Timer? _poll;

  bool get _isScreen => widget.kind == HostPermissionKind.screen;
  bool get _isFullDisk => widget.kind == HostPermissionKind.fullDisk;

  @override
  void initState() {
    super.initState();
    if (!ORRemote.supported) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final granted = await ORRemote.hostPermissions();
    if (!mounted || granted == _granted) return;
    setState(() => _granted = granted);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final granted = _granted;
    final isGranted =
        granted != null &&
        switch (widget.kind) {
          HostPermissionKind.screen => granted.screen,
          HostPermissionKind.input => granted.input,
          HostPermissionKind.fullDisk => granted.fullDisk,
        };
    final isPending = _isScreen && granted?.screenPending == true;
    final defaultIcon = switch (widget.kind) {
      HostPermissionKind.screen => Icons.screen_share_outlined,
      HostPermissionKind.input => Icons.mouse_outlined,
      HostPermissionKind.fullDisk => Icons.folder_outlined,
    };
    final rowTitle = switch (widget.kind) {
      HostPermissionKind.screen => s.screenRecording,
      HostPermissionKind.input => s.accessibility,
      HostPermissionKind.fullDisk => s.fullDiskAccess,
    };
    final rowSubtitle = isPending
        ? s.reopenToApplyHint
        : switch (widget.kind) {
            HostPermissionKind.screen => s.screenRecordingHint,
            HostPermissionKind.input => s.accessibilityHint,
            HostPermissionKind.fullDisk => s.fullDiskAccessHint,
          };
    final defaultReason = switch (widget.kind) {
      HostPermissionKind.screen => s.needScreenPermission,
      HostPermissionKind.input => s.needInputPermission,
      HostPermissionKind.fullDisk => s.needFullDiskPermission,
    };

    return ORDialog(
      icon: widget.icon ?? defaultIcon,
      title: widget.title ?? s.permissionTitle,
      width: 420,
      closeTooltip: s.done,
      actions: [
        ORButton(
          label: isGranted ? s.done : s.later,
          variant:
              isGranted ? ORButtonVariant.primary : ORButtonVariant.secondary,
          onPressed: () => Navigator.pop(context),
        ),
        if (!isGranted)
          ORButton(
            label: isPending ? s.reopen : s.openSystemSettings,
            onPressed: () {
              if (isPending) {
                unawaited(ORRemote.relaunch());
              } else {
                unawaited(
                  ORRemote.openPermissionSettings(
                    screen: _isScreen,
                    fullDisk: _isFullDisk,
                  ),
                );
              }
            },
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.reason ?? defaultReason,
            style: t.body.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: ORSpace.md),
          ORListGroup(
            children: [
              ORListRow(
                icon: defaultIcon,
                title: rowTitle,
                subtitle: rowSubtitle,
                trailing: isGranted ? _grantedBadge(context) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HostPermissionsChecklistDialog extends StatefulWidget {
  const _HostPermissionsChecklistDialog();

  @override
  State<_HostPermissionsChecklistDialog> createState() =>
      _HostPermissionsChecklistDialogState();
}

class _HostPermissionsChecklistDialogState
    extends State<_HostPermissionsChecklistDialog>
    with WidgetsBindingObserver {
  _HostPermissionStatus? _granted;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    if (!ORRemote.supported) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final granted = await ORRemote.hostPermissions();
    if (!mounted || granted == _granted) return;
    setState(() => _granted = granted);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.or.colors;
    final t = context.or.text;
    final granted = _granted;
    final allGranted =
        granted != null &&
        granted.fullDisk &&
        granted.screen &&
        granted.input;
    Widget actionButton(String label, VoidCallback onPressed, {bool primary = false}) =>
        ORButton(
          label: label,
          variant: primary ? ORButtonVariant.primary : ORButtonVariant.secondary,
          size: ORButtonSize.small,
          onPressed: onPressed,
        );
    return ORDialog(
      icon: Icons.verified_user_outlined,
      title: s.startupPermissionsTitle,
      width: 480,
      closeTooltip: s.done,
      actions: [
        ORButton(
          label: allGranted ? s.done : s.later,
          variant:
              allGranted ? ORButtonVariant.primary : ORButtonVariant.secondary,
          onPressed: () => Navigator.pop(context),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.startupPermissionsBody,
            style: t.body.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: ORSpace.md),
          ORListGroup(
            children: [
              ORListRow(
                icon: Icons.folder_outlined,
                title: s.fullDiskAccess,
                subtitle: s.fullDiskAccessHint,
                trailing: granted?.fullDisk == true
                    ? _grantedBadge(context)
                    : actionButton(
                        s.grantPermission,
                        () => unawaited(
                          ORRemote.openPermissionSettings(fullDisk: true),
                        ),
                      ),
              ),
              ORListRow(
                icon: Icons.screen_share_outlined,
                title: s.screenRecording,
                subtitle: granted?.screenPending == true
                    ? s.reopenToApplyHint
                    : s.screenRecordingHint,
                trailing: granted?.screen == true
                    ? _grantedBadge(context)
                    : granted?.screenPending == true
                    ? actionButton(
                        s.reopen,
                        () => unawaited(ORRemote.relaunch()),
                        primary: true,
                      )
                    : actionButton(
                        s.grantPermission,
                        () => unawaited(
                          ORRemote.openPermissionSettings(screen: true),
                        ),
                      ),
              ),
              ORListRow(
                icon: Icons.mouse_outlined,
                title: s.accessibility,
                subtitle: s.accessibilityHint,
                trailing: granted?.input == true
                    ? _grantedBadge(context)
                    : actionButton(
                        s.grantPermission,
                        () => unawaited(
                          ORRemote.openPermissionSettings(screen: false),
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact main-window reminder shown on macOS when any host permission is
/// missing, letting the user open the unified checklist anytime without
/// nagging with modal dialogs on every launch.
class HostPermissionBanner extends StatefulWidget {
  const HostPermissionBanner({super.key});

  @override
  State<HostPermissionBanner> createState() => _HostPermissionBannerState();
}

class _HostPermissionBannerState extends State<HostPermissionBanner>
    with WidgetsBindingObserver {
  _HostPermissionStatus? _granted;
  bool _dismissed = false;

  bool get _enabled => MacPermissionGuide.supported;

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _permissionRefreshSignal.addListener(_onSignal);
    unawaited(_refresh());
  }

  void _onSignal() => unawaited(_refresh());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    if (_enabled) {
      _permissionRefreshSignal.removeListener(_onSignal);
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  Future<void> _refresh() async {
    final granted = await ORRemote.hostPermissions();
    if (!mounted || granted == _granted) return;
    setState(() => _granted = granted);
  }

  Future<void> _openGuide() async {
    await showHostPermissionsChecklistDialog(context);
    if (mounted) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final granted = _granted;
    if (!_enabled || _dismissed || granted == null) {
      return const SizedBox.shrink();
    }
    final s = S.of(context);
    final missing = [
      if (!granted.fullDisk) s.fullDiskAccess,
      if (!granted.screen) s.screenRecording,
      if (!granted.input) s.accessibility,
    ];
    if (missing.isEmpty) return const SizedBox.shrink();
    final c = context.or.colors;
    final t = context.or.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(ORSpace.lg, ORSpace.sm, ORSpace.lg, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ORSpace.md,
          vertical: ORSpace.sm,
        ),
        decoration: BoxDecoration(
          color: c.warning.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(ORRadius.md),
          border: Border.all(color: c.warning.withValues(alpha: 0.30)),
        ),
        child: Row(
          children: [
            Icon(Icons.shield_outlined, size: 17, color: c.warning),
            const SizedBox(width: ORSpace.sm),
            Expanded(
              child: Text(
                s.missingPermissionsBanner(missing),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.label.copyWith(color: c.textPrimary),
              ),
            ),
            const SizedBox(width: ORSpace.sm),
            ORButton(
              label: s.enablePermissions,
              variant: ORButtonVariant.secondary,
              size: ORButtonSize.small,
              onPressed: () => unawaited(_openGuide()),
            ),
            const SizedBox(width: ORSpace.xs),
            ORPressable(
              onTap: () => setState(() => _dismissed = true),
              semanticLabel: s.close,
              builder: (context, state) => Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  AppIcons.close,
                  size: 16,
                  color: state.hovered ? c.textPrimary : c.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings › 安全: macOS permissions and desktop host setup.
/// Refreshes while shown.
class HostPermissionRows extends StatefulWidget {
  const HostPermissionRows({super.key});

  @override
  State<HostPermissionRows> createState() => _HostPermissionRowsState();
}

class _HostPermissionRowsState extends State<HostPermissionRows>
    with WidgetsBindingObserver {
  _HostPermissionStatus? _granted;
  ({bool installed, bool running, bool virtualDisplay, bool needsUpdate})?
  _service;
  String? _micSetupIssue;
  String? _micInstallError;
  bool _installingMic = false;

  /// What is being installed ('service', 'vdd'), and what failed.
  String? _installing;
  final _failed = <String>{};
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    if (!ORRemote.supported) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final granted = await ORRemote.hostPermissions();
    final service = await ORRemote.hostService();
    final micSetupIssue = await ORRemote.hostMicrophoneSetupIssue();
    if (mounted &&
        (granted != _granted ||
            service != _service ||
            micSetupIssue != _micSetupIssue)) {
      setState(() {
        _granted = granted;
        _service = service;
        _micSetupIssue = micSetupIssue;
      });
    }
  }

  Future<void> _installMicrophone() async {
    if (_installingMic) return;
    setState(() {
      _installingMic = true;
      _micInstallError = null;
    });
    final error = await ORRemote.installHostMicrophone();
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    setState(() {
      _installingMic = false;
      _micInstallError = error;
    });
  }

  Future<void> _install(String what) async {
    setState(() {
      _installing = what;
      _failed.remove(what);
    });
    final ok = await ORRemote.installHostService(virtualDisplay: what == 'vdd');
    if (!mounted) return;
    setState(() {
      _installing = null;
      if (!ok) _failed.add(what);
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final granted = _granted;
    if (!ORRemote.supported || granted == null) return const SizedBox.shrink();
    final s = S.of(context);
    final micIssue = _micSetupIssue;
    final windowsMic = micIssue == 'windows-virtual-device-missing';
    final micNeedsDriver = windowsMic || micIssue == 'no-virtual-device';
    const spinner = SizedBox(
      width: 18,
      height: 18,
      child: ORLoading(strokeWidth: 2),
    );
    Widget button(String label, VoidCallback onPressed, {bool primary = false}) =>
        ORButton(
          label: label,
          variant: primary ? ORButtonVariant.primary : ORButtonVariant.secondary,
          size: ORButtonSize.small,
          onPressed: onPressed,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ORSectionHeader(title: s.hostPermissions),
        ORListGroup(
          children: [
            ORListRow(
              icon: Icons.screen_share_outlined,
              title: s.screenRecording,
              subtitle: granted.screenPending
                  ? s.reopenToApplyHint
                  : s.screenRecordingHint,
              trailing: granted.screen
                  ? _grantedBadge(context)
                  : granted.screenPending
                  ? button(
                      s.reopen,
                      () => unawaited(ORRemote.relaunch()),
                      primary: true,
                    )
                  : button(
                      s.grantPermission,
                      () => unawaited(
                        ORRemote.openPermissionSettings(screen: true),
                      ),
                    ),
            ),
            ORListRow(
              icon: Icons.mouse_outlined,
              title: s.accessibility,
              subtitle: s.accessibilityHint,
              trailing: granted.input
                  ? _grantedBadge(context)
                  : button(
                      s.grantPermission,
                      () => unawaited(
                        ORRemote.openPermissionSettings(screen: false),
                      ),
                    ),
            ),
            if (_isMacOS)
              ORListRow(
                icon: Icons.folder_outlined,
                title: s.fullDiskAccess,
                subtitle: s.fullDiskAccessHint,
                trailing: granted.fullDisk
                    ? _grantedBadge(context)
                    : button(
                        s.grantPermission,
                        () => unawaited(
                          ORRemote.openPermissionSettings(fullDisk: true),
                        ),
                      ),
              ),
            if (_service case final service?) ...[
              ORListRow(
                icon: Icons.lock_person_outlined,
                title: s.secureDesktop,
                subtitle: _failed.contains('service')
                    ? s.installFailed
                    : s.secureDesktopHint,
                trailing:
                    service.installed && service.running && !service.needsUpdate
                    ? _grantedBadge(context)
                    : _installing == 'service'
                    ? spinner
                    : button(
                        service.needsUpdate ? s.updateNow : s.install,
                        () => unawaited(_install('service')),
                        primary: true,
                      ),
              ),
              ORListRow(
                icon: Icons.add_to_queue_outlined,
                title: s.virtualDisplayDriver,
                subtitle: _failed.contains('vdd')
                    ? s.installFailed
                    : s.virtualDisplayDriverHint,
                // The service turns it on and off: install that first.
                trailing: service.virtualDisplay
                    ? _grantedBadge(context)
                    : _installing == 'vdd'
                    ? spinner
                    : button(
                        s.install,
                        () => unawaited(_install('vdd')),
                        primary: service.installed && service.running,
                      ),
              ),
            ],
            if (micIssue != null)
              ORListRow(
                icon: Icons.mic_outlined,
                title: s.micVirtualInput,
                subtitle: _installingMic
                    ? s.micConfirmLocalInstall(windows: windowsMic)
                    : micNeedsDriver && _micInstallError == null
                    ? (windowsMic ? s.micWindowsSetupHint : s.micSetupHint)
                    : s.microphoneError(_micInstallError ?? micIssue),
                trailing: _installingMic
                    ? spinner
                    : micNeedsDriver
                    ? button(
                        s.install,
                        () => unawaited(_installMicrophone()),
                        primary: true,
                      )
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}
