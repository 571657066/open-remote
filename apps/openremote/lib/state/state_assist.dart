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

part of '../state.dart';

/// Remote assistance settings and bookmarked favorite devices on [AppState].
extension AppStateAssist on AppState {
  void _clearAssistState() {
    _assistRead++;
    _assistSettings = null;
    _assistLoading = false;
    _assistError = null;
    _favoritesRead++;
    _favorites = const [];
    _favoritesLoading = false;
    _favoritesError = null;
  }

  Future<void> refreshAssistSettings({bool silent = false}) async {
    final devId = client.device?.id;
    final token = client.session?.token;
    if (!connected || token == null || devId == null || !ORRemote.supported) {
      return;
    }
    final request = ++_assistRead;
    if (!silent) _set(() => _assistLoading = true);
    try {
      final settings = await client.assistSettings(devId);
      if (request != _assistRead || token != client.session?.token) return;
      _set(() {
        _assistSettings = settings;
        _assistLoading = false;
        _assistError = null;
      });
    } on ORClientFailure catch (e) {
      if (request != _assistRead || token != client.session?.token) return;
      _set(() {
        _assistLoading = false;
        _assistError = e.message ?? e.code;
      });
    }
  }

  Future<AssistSettings?> updateAssistSettings({
    bool? enabled,
    String? verifyMode,
    String? refreshPolicy,
    String? fixedPassword,
  }) async {
    if (!connected) {
      if (!AppState.demoMode) return null;
      _demoAssist = AssistSettings(
        deviceId: _demoAssist.deviceId,
        assistId: _demoAssist.assistId,
        enabled: enabled ?? _demoAssist.enabled,
        verifyMode: verifyMode ?? _demoAssist.verifyMode,
        refreshPolicy: refreshPolicy ?? _demoAssist.refreshPolicy,
        tempCode: _demoAssist.tempCode,
        tempCodeAt: _demoAssist.tempCodeAt,
        hasFixedPassword: fixedPassword == null
            ? _demoAssist.hasFixedPassword
            : fixedPassword.isNotEmpty,
      );
      _notify();
      return _demoAssist;
    }
    final devId = client.device?.id;
    if (!client.signedIn || devId == null) return null;
    final settings = await client.updateAssistSettings(
      devId,
      enabled: enabled,
      verifyMode: verifyMode,
      refreshPolicy: refreshPolicy,
      fixedPassword: fixedPassword,
    );
    _set(() {
      _assistRead++;
      _assistSettings = settings;
      _assistLoading = false;
      _assistError = null;
    });
    return settings;
  }

  Future<AssistSettings?> refreshAssistCode() async {
    if (!connected) {
      if (!AppState.demoMode) return null;
      const chars = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
      final r = Random.secure();
      final next = List.generate(
        8,
        (_) => chars[r.nextInt(chars.length)],
      ).join();
      _demoAssist = AssistSettings(
        deviceId: _demoAssist.deviceId,
        assistId: _demoAssist.assistId,
        enabled: _demoAssist.enabled,
        verifyMode: _demoAssist.verifyMode,
        refreshPolicy: _demoAssist.refreshPolicy,
        tempCode: next,
        tempCodeAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        hasFixedPassword: _demoAssist.hasFixedPassword,
      );
      _notify();
      return _demoAssist;
    }
    final devId = client.device?.id;
    if (!client.signedIn || devId == null) return null;
    final settings = await client.refreshAssistCode(devId);
    _set(() {
      _assistRead++;
      _assistSettings = settings;
      _assistLoading = false;
      _assistError = null;
    });
    return settings;
  }

  Future<void> refreshFavorites({bool silent = false}) async {
    final token = client.session?.token;
    if (!connected || token == null) return;
    final request = ++_favoritesRead;
    if (!silent) _set(() => _favoritesLoading = true);
    try {
      final list = await client.favorites();
      if (request != _favoritesRead || token != client.session?.token) return;
      _set(() {
        _favorites = list;
        _favoritesLoading = false;
        _favoritesError = null;
      });
    } on ORClientFailure catch (e) {
      if (request != _favoritesRead || token != client.session?.token) return;
      _set(() {
        _favoritesLoading = false;
        _favoritesError = e.message ?? e.code;
      });
    }
  }

  Future<FavoriteDevice?> addFavorite({
    required String assistId,
    String? code,
    String? alias,
  }) async {
    final normalized = normalizeAssistId(assistId);
    if (!connected) {
      if (!AppState.demoMode) throw const ORClientFailure(noServer);
      if (!isValidAssistId(normalized)) {
        throw const ORClientFailure(ORClientFailure.invalidRequest);
      }
      if (_demoFavorites.any((f) => f.assistId == normalized)) {
        throw const ORClientFailure('http_409', '该设备已在收藏列表中');
      }
      final created = FavoriteDevice(
        assistId: normalized,
        alias: alias?.trim() ?? '',
        name: 'Partner-${normalized.substring(6)}',
        platform: 'windows',
        online: true,
        busy: false,
        acceptsAssist: true,
        hasSavedCode: code != null && code.trim().isNotEmpty,
        addedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      _demoFavorites.insert(0, created);
      _notify();
      return created;
    }
    final created = await client.addFavorite(
      assistId: normalized,
      code: code,
      alias: alias,
    );
    await refreshFavorites();
    return created;
  }

  Future<FavoriteDevice?> updateFavorite(
    String assistId, {
    String? alias,
    String? code,
    bool clearCode = false,
  }) async {
    final normalized = normalizeAssistId(assistId);
    if (!connected) {
      if (!AppState.demoMode) return null;
      final idx = _demoFavorites.indexWhere((f) => f.assistId == normalized);
      if (idx < 0) return null;
      final old = _demoFavorites[idx];
      final updated = FavoriteDevice(
        assistId: old.assistId,
        alias: alias?.trim() ?? old.alias,
        name: old.name,
        platform: old.platform,
        online: old.online,
        busy: old.busy,
        acceptsAssist: old.acceptsAssist,
        hasSavedCode: clearCode
            ? false
            : (code != null ? code.trim().isNotEmpty : old.hasSavedCode),
        addedAt: old.addedAt,
        lastUsedAt: old.lastUsedAt,
      );
      _demoFavorites[idx] = updated;
      _notify();
      return updated;
    }
    final updated = await client.updateFavorite(
      normalized,
      alias: alias,
      code: code,
      clearCode: clearCode,
    );
    await refreshFavorites();
    return updated;
  }

  Future<void> removeFavorite(String assistId) async {
    final normalized = normalizeAssistId(assistId);
    if (!connected) {
      if (!AppState.demoMode) return;
      _demoFavorites.removeWhere((f) => f.assistId == normalized);
      _notify();
      return;
    }
    await client.removeFavorite(normalized);
    await refreshFavorites();
  }
}
