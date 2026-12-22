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

import '../macos_app.dart';
import '../strings.dart';

class MacGeneralSettings extends StatefulWidget {
  const MacGeneralSettings({super.key, this.header, this.extraRows = const []});

  final String? header;
  final List<Widget> extraRows;

  @override
  State<MacGeneralSettings> createState() => _MacGeneralSettingsState();
}

class _MacGeneralSettingsState extends State<MacGeneralSettings>
    with WidgetsBindingObserver {
  MacAppPreferences? _preferences;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apply(MacApp.preferences);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _apply(MacApp.preferences);
  }

  Future<void> _apply(Future<MacAppPreferences> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    MacAppPreferences? next;
    var failed = false;
    try {
      next = await operation();
    } on Exception {
      failed = true;
      // Re-read the system state after a failed mutation.
      try {
        next = await MacApp.preferences();
      } on Exception {
        // Keep the last known settings available for retry.
      }
    } finally {
      if (mounted) {
        setState(() {
          _preferences = next ?? _preferences;
          _failed = failed;
          _busy = false;
        });
      }
    }
  }

  Future<bool> _confirmAWDL({
    required bool remove,
    required bool authorize,
  }) async {
    final s = S.of(context);
    return await showOUDialog<bool>(
          context,
          builder: (dialogContext) => ORDialog(
            title: remove ? s.macRemoveAWDLHelper : s.macPauseAWDL,
            closeTooltip: s.close,
            actions: [
              ORButton(
                label: s.cancel,
                variant: ORButtonVariant.secondary,
                onPressed: () => Navigator.pop(dialogContext, false),
              ),
              ORButton(
                label: remove ? s.remove : s.macEnableAWDL,
                variant: remove
                    ? ORButtonVariant.danger
                    : ORButtonVariant.primary,
                onPressed: () => Navigator.pop(dialogContext, true),
              ),
            ],
            child: Text(
              remove
                  ? s.macRemoveAWDLHint
                  : [
                      if (authorize) s.macAWDLAuthorization,
                      s.macAWDLEffects,
                    ].join('\n\n'),
              style: dialogContext.or.text.body,
            ),
          ),
        ) ==
        true;
  }

  Future<void> _setAWDL(bool enabled, MacAppPreferences prefs) async {
    final s = S.of(context);
    final needsHelper = prefs.awdlHelper != MacAWDLHelper.ready;
    if (enabled &&
        (!prefs.awdlExplained || needsHelper) &&
        !await _confirmAWDL(remove: false, authorize: needsHelper)) {
      return;
    }
    if (!mounted) return;
    await _apply(() => MacApp.setPauseAWDL(enabled, s.macAWDLAuthorization));
  }

  Future<void> _removeAWDL() async {
    final prompt = S.of(context).macRemoveAWDLHelper;
    if (!await _confirmAWDL(remove: true, authorize: true) || !mounted) return;
    await _apply(() => MacApp.removeAWDLHelper(prompt));
  }

  Widget _select<T>(
    T current,
    Map<T, String> labels,
    Future<MacAppPreferences> Function(T) update,
  ) => Builder(
    builder: (anchor) => ORSelectField(
      value: labels[current]!,
      onTap: _busy
          ? null
          : () async {
              final selected = await showOUPopover<T>(
                anchor,
                builder: (context) => ORMenuPanel(
                  width: 238,
                  entries: [
                    for (final entry in labels.entries)
                      ORMenuItem(
                        label: entry.value,
                        checked: entry.key == current,
                        onTap: () => Navigator.pop(context, entry.key),
                      ),
                  ],
                ),
              );
              if (!mounted || selected == null || selected == current) return;
              await _apply(() => update(selected));
            },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final prefs = _preferences;
    final status = prefs?.loginStatus;
    final pending = status == MacLoginStatus.requiresApproval;
    // A bundle that macOS has yet to register can report "not found".
    final loginAvailable = status != MacLoginStatus.unsupported;
    return ORListGroup(
      header: widget.header,
      children: [
        if (prefs != null) ...[
          ORListRow(
            title: s.launchAtLogin,
            subtitle: switch (status) {
              MacLoginStatus.requiresApproval => s.macLoginApproval,
              MacLoginStatus.unsupported => s.macLoginUnsupported,
              MacLoginStatus.unavailable => s.macLoginUnavailable,
              _ => s.macLoginHint,
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (pending) ...[
                  ORButton(
                    label: s.openSystemSettings,
                    size: ORButtonSize.small,
                    variant: ORButtonVariant.secondary,
                    onPressed: _busy
                        ? null
                        : () => _apply(MacApp.openLoginItems),
                  ),
                  const SizedBox(width: ORSpace.sm),
                ],
                ORSwitch(
                  value: status == MacLoginStatus.enabled || pending,
                  onChanged: _busy || !loginAvailable
                      ? null
                      : (enabled) =>
                            _apply(() => MacApp.setLaunchAtLogin(enabled)),
                ),
              ],
            ),
          ),
          ORListRow(
            title: s.macKeepAwake,
            subtitle: s.macKeepAwakeHint,
            trailing: _select(prefs.wakeMode, {
              MacWakeMode.system: s.followSystem,
              MacWakeMode.pluggedIn: s.macWakePluggedIn,
              MacWakeMode.always: s.macWakeAlways,
            }, MacApp.setWakeMode),
          ),
          ORListRow(
            title: s.macPauseAWDL,
            subtitle: prefs.pauseAWDL && prefs.awdlHelper != MacAWDLHelper.ready
                ? s.macAWDLNeedsSetup
                : s.macPauseAWDLHint,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (prefs.pauseAWDL &&
                    prefs.awdlHelper != MacAWDLHelper.ready) ...[
                  ORButton(
                    label: s.macAWDLSetup,
                    size: ORButtonSize.small,
                    onPressed: _busy ? null : () => _setAWDL(true, prefs),
                  ),
                  const SizedBox(width: ORSpace.sm),
                ],
                if (prefs.awdlHelper != MacAWDLHelper.missing) ...[
                  ORButton(
                    label: s.macRemoveAWDLHelper,
                    size: ORButtonSize.small,
                    variant: ORButtonVariant.secondary,
                    onPressed: _busy ? null : _removeAWDL,
                  ),
                  const SizedBox(width: ORSpace.sm),
                ],
                ORSwitch(
                  value: prefs.pauseAWDL,
                  onChanged: _busy
                      ? null
                      : (enabled) => _setAWDL(enabled, prefs),
                ),
              ],
            ),
          ),
          ORListRow(
            title: s.closeWindow,
            subtitle: prefs.closeAction == MacCloseAction.hide
                ? s.macHideWindowHint
                : s.macQuitWindowHint,
            trailing: _select(prefs.closeAction, {
              MacCloseAction.hide: s.macHideWindow,
              MacCloseAction.quit: s.macQuitWindow,
            }, MacApp.setCloseAction),
          ),
        ] else if (!_failed)
          ORLoadingState(
            padding: const EdgeInsets.symmetric(vertical: ORSpace.md),
            size: 22,
            strokeWidth: 2,
            message: s.macLoadingSettings,
          ),
        if (_failed)
          ORListRow(
            title: s.macSettingsFailed,
            trailing: ORButton(
              label: s.macRetrySettings,
              size: ORButtonSize.small,
              variant: ORButtonVariant.secondary,
              onPressed: _busy ? null : () => _apply(MacApp.preferences),
            ),
          ),
        ...widget.extraRows,
      ],
    );
  }
}
