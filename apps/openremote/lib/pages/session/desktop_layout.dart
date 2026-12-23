// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
