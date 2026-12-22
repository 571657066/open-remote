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

import 'dart:ui';

/// The host may assign new IDs after reconnect. Persist numbered tabs, never
/// the decoder slots (slot zero is whichever display started the session).
class DesktopLayout {
  List<String> ids = const [];
  final _outside = <String>{};
  String? selected;
  bool tile = false;
  bool contains(String id) => _outside.contains(id);
  Set<String> get outside => Set.unmodifiable(_outside);

  void sync(List<String> order, String? active) {
    ids = List.unmodifiable(order);
    _outside.retainAll(ids);
    if (_outside.length == ids.length) _outside.clear();
    if (_outside.isEmpty ||
        !ids.contains(selected) ||
        _outside.contains(selected)) {
      selected = ids.contains(active) && !_outside.contains(active)
          ? active
          : ids.where((id) => !_outside.contains(id)).firstOrNull;
    }
  }

  bool detach(String id) {
    if (!ids.contains(id) ||
        _outside.length >= ids.length - 1 ||
        !_outside.add(id)) {
      return false;
    }
    tile = false;
    if (selected == id) {
      selected = ids.firstWhere((other) => !_outside.contains(other));
    }
    return true;
  }

  void separate() {
    tile = true;
    _outside
      ..clear()
      ..addAll(ids.where((id) => id != selected));
  }

  bool dock(String id) {
    if (!_outside.remove(id)) return false;
    tile = false;
    return true;
  }

  void reset() {
    _outside.clear();
    tile = false;
  }

  String get snapshot => tile ? 'all' : _outside.map(ids.indexOf).join(',');
  void restore(String value) {
    reset();
    if (value == 'all') {
      separate();
    } else {
      for (final field in value.split(',')) {
        final index = int.tryParse(field);
        if (index != null && index >= 0 && index < ids.length) {
          detach(ids[index]);
        }
      }
    }
  }

  static bool shouldDetach(Rect window, Offset pointer) =>
      !window.inflate(4).contains(pointer);
}

class SessionCloseGuard {
  bool _asking = false;
  bool accepted = false;
  Future<bool> request(Future<bool> Function() prompt) async {
    if (accepted) return true;
    if (_asking) return false;
    _asking = true;
    try {
      return accepted = await prompt();
    } finally {
      _asking = false;
    }
  }
}
