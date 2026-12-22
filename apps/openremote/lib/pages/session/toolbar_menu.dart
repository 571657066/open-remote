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

// macOS desktop_multi_window has already attached its implicit view before
// plugin registration. Send data and scoped action IDs to its child isolate,
// never session objects, credentials, or callbacks.
class ToolbarMenu {
  final _actions = <String, void Function(double?)>{};
  static const _icons = [
    Icons.desktop_windows_outlined,
    Icons.switch_video_outlined,
    Icons.tune_rounded,
    Icons.crop_square_rounded,
    Icons.open_in_new_rounded,
    Icons.volume_up_outlined,
    Icons.volume_off_outlined,
    Icons.shield_outlined,
    Icons.visibility_off_outlined,
    Icons.mouse_outlined,
    Icons.keyboard_outlined,
    Icons.keyboard_command_key_rounded,
    Icons.mic_outlined,
    Icons.mic_off_outlined,
    Icons.inventory_2_outlined,
    Icons.drive_file_move_outlined,
    Icons.grid_view_rounded,
    Icons.fullscreen_exit_rounded,
    Icons.fullscreen_rounded,
    Icons.logout_rounded,
    Icons.grid_view_outlined,
    Icons.view_quilt_outlined,
  ];
  static IconData? _icon(int index) => index < 0 ? null : _icons[index];
  static int _index(IconData? icon) => icon == null ? -1 : _icons.indexOf(icon);

  void invoke(String key, double? value) => _actions[key]?.call(value);

  List<Object> snapshot(List<ORMenuEntry> entries) {
    _actions.clear();
    String? action(String key, VoidCallback? callback) {
      if (callback == null) return null;
      _actions[key] = (_) => callback();
      return key;
    }

    String? slider(String key, ValueChanged<double>? callback) {
      if (callback == null) return null;
      _actions[key] = (v) {
        if (v != null) callback(v);
      };
      return key;
    }

    List<Object> encode(List<ORMenuEntry> items, String parent) =>
        items.indexed.map<Object>((pair) {
          final (i, item) = pair;
          final id = '$parent/$i';
          return switch (item) {
            ORMenuDivider() => const ['divider'],
            ORMenuHeader() => ['header', item.label],
            ORMenuItem() => [
              'item',
              item.label,
              _index(item.icon),
              item.shortcut,
              item.checked,
              item.destructive,
              item.enabled,
              item.detail,
              item.badge,
              action('$id:${item.label}', item.enabled ? item.onTap : null),
              if (item.children != null) encode(item.children!, id),
            ],
            ORMenuSlider() => [
              'slider',
              item.label,
              item.value,
              item.min,
              item.max,
              _index(item.icon),
              _index(item.mutedIcon),
              item.muted,
              item.enabled,
              slider('$id/change', item.onChanged),
              slider('$id/end', item.onChangeEnd),
              action('$id/mute', item.onToggleMute),
            ],
          };
        }).toList();
    return encode(entries, '');
  }

  static List<ORMenuEntry> restore(
    List data,
    void Function(String, double?) send,
  ) {
    VoidCallback? tap(String? key) =>
        key == null ? null : () => send(key, null);
    ValueChanged<double>? change(String? key) =>
        key == null ? null : (v) => send(key, v);
    return [
      for (final row in data)
        switch (row[0]) {
          'item' => ORMenuItem(
            label: row[1],
            icon: _icon(row[2]),
            shortcut: row[3],
            checked: row[4],
            destructive: row[5],
            enabled: row[6],
            detail: row[7],
            badge: row[8],
            onTap: tap(row[9]),
            children: row.length > 10 ? restore(row[10], send) : null,
          ),
          'slider' => ORMenuSlider(
            label: row[1],
            value: row[2],
            min: row[3],
            max: row[4],
            icon: _icon(row[5]),
            mutedIcon: _icon(row[6]),
            muted: row[7],
            enabled: row[8],
            onChanged: change(row[9]),
            onChangeEnd: change(row[10]),
            onToggleMute: tap(row[11]),
          ),
          'header' => ORMenuHeader(row[1]),
          _ => const ORMenuDivider(),
        },
    ];
  }
}
