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

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../strings.dart';

enum CloseAction { tray, quit }

abstract final class WinApp {
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
}

/// Closing the main window on Windows and Linux. macOS keeps its own setting.
abstract final class CloseToTray {
  static const _hintKey = 'desktop.trayHintShown';

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static String get _key => '${defaultTargetPlatform.name}.closeAction';

  static Future<CloseAction> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_key) == CloseAction.quit.name) return CloseAction.quit;
    } catch (_) {}
    return CloseAction.tray;
  }

  /// Applies the saved choice to the window on startup.
  static Future<void> sync() async {
    if (!supported) return;
    final action = await load();
    try {
      await OpenRemoteNative.setCloseAction(action.name);
    } catch (_) {}
  }

  static Future<void> save(CloseAction action) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, action.name);
    await OpenRemoteNative.setCloseAction(action.name);
  }

  /// Explains the first hidden window, once.
  static Future<void> hint(S s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_hintKey) == true) return;
      await prefs.setBool(_hintKey, true);
      await OpenRemoteNative.showTrayHint(s.trayHintTitle, s.trayHintBody);
    } catch (_) {}
  }
}

class DesktopGeneralSettings extends StatefulWidget {
  const DesktopGeneralSettings({
    super.key,
    this.header,
    this.extraRows = const [],
  });

  final String? header;
  final List<Widget> extraRows;

  @override
  State<DesktopGeneralSettings> createState() => _DesktopGeneralSettingsState();
}

class _DesktopGeneralSettingsState extends State<DesktopGeneralSettings> {
  bool _launchAtLogin = false;
  CloseAction _closeAction = CloseAction.tray;
  bool _loaded = false;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final savedClose = await CloseToTray.load();
    final native = await OpenRemoteNative.winPreferences();
    if (!mounted) return;
    setState(() {
      _launchAtLogin = native?['launchAtLogin'] == true;
      _closeAction = savedClose;
      _loaded = true;
    });
  }

  Future<void> _mutate(Future<void> Function() op) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    var failed = false;
    try {
      await op();
    } catch (_) {
      failed = true;
    }
    final native = await OpenRemoteNative.winPreferences();
    final savedClose = await CloseToTray.load();
    if (!mounted) return;
    setState(() {
      if (native != null) _launchAtLogin = native['launchAtLogin'] == true;
      _closeAction = savedClose;
      _failed = failed;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final labels = {
      CloseAction.tray: s.minimizeToTray,
      CloseAction.quit: s.macQuitWindow,
    };
    return ORListGroup(
      header: widget.header,
      children: [
        if (_loaded) ...[
          if (WinApp.supported)
            ORListRow(
              title: s.launchAtLogin,
            trailing: ORSwitch(
              value: _launchAtLogin,
              onChanged: _busy
                  ? null
                  : (enabled) => _mutate(() async {
                        await OpenRemoteNative.winSetLaunchAtLogin(enabled);
                      }),
            ),
          ),
          ORListRow(
            title: s.closeWindow,
            subtitle: _closeAction == CloseAction.quit
                ? s.closeQuitsHint
                : WinApp.supported
                ? s.closeToTrayHint
                : s.closeToTrayHintLinux,
            trailing: Builder(
              builder: (anchor) => ORSelectField(
                value: labels[_closeAction]!,
                onTap: _busy
                    ? null
                    : () async {
                        final selected = await showOUPopover<CloseAction>(
                          anchor,
                          builder: (context) => ORMenuPanel(
                            width: 220,
                            entries: [
                              for (final entry in labels.entries)
                                ORMenuItem(
                                  label: entry.value,
                                  checked: entry.key == _closeAction,
                                  onTap: () => Navigator.pop(context, entry.key),
                                ),
                            ],
                          ),
                        );
                        if (!mounted ||
                            selected == null ||
                            selected == _closeAction) {
                          return;
                        }
                        await _mutate(() => CloseToTray.save(selected));
                      },
              ),
            ),
          ),
          if (_failed)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ORSpace.lg,
                0,
                ORSpace.lg,
                ORSpace.md,
              ),
              child: Text(
                s.saveFailed,
                style: context.or.text.label.copyWith(
                  color: context.or.colors.danger,
                ),
              ),
            ),
        ],
        ...widget.extraRows,
      ],
    );
  }
}
