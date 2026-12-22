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
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:openremote_native/openremote_native.dart';

/// Owns one authorized clipboard session and serializes reads and writes.
class SessionClipboard {
  SessionClipboard(this.viewer, {required this.active});

  final ORRemoteViewer viewer;
  final bool Function() active;
  bool allowed = false;
  bool rich = false;
  bool _closed = false;
  bool _manual = false;
  bool _legacyReady = false;
  Timer? _syncTimer;
  int _syncGeneration = 0;
  Future<void>? _polling;
  String? _localRevision;
  String? _remoteRevision;
  bool _legacyBaselineSet = false;
  String? _legacyText;
  String? _requestId;
  String? _legacyAction;
  Completer<Map<String, Object?>?>? _response;
  int _sequence = 0;

  bool get _active => !_closed && allowed && active();
  bool get syncAvailable => !_closed && allowed && (rich || _legacyReady);

  void onEvent(Map<String, Object?> event) {
    switch (event['kind']) {
      case 'accepted':
        allowed = event['mode'] == 'control' && event['clipboard'] == true;
      case 'channel':
        if (event['channel'] == 'clipboard-v2') rich = true;
        if (event['channel'] == 'clipboard-v1') _legacyReady = true;
      case 'clipboard-v2':
        final clip = event['richClip'];
        if (clip is Map && _requestId != null && clip['id'] == _requestId) {
          _complete(Map<String, Object?>.from(clip));
        }
      case 'clipboard':
        final clip = event['clip'];
        if (clip is Map &&
            _legacyAction != null &&
            (clip['action'] == _legacyAction ||
                clip['action'] == 'unavailable')) {
          _complete(Map<String, Object?>.from(clip));
        }
      case 'ended':
        close();
    }
  }

  void close() {
    _closed = true;
    setSyncEnabled(false);
    _complete(null);
  }

  void _complete(Map<String, Object?>? clip) {
    final pending = _response;
    if (pending != null && !pending.isCompleted) pending.complete(clip);
  }

  Future<Map<String, Object?>?> _request(Map<String, Object?> command) async {
    if (!_active || _response != null || (!rich && !_legacyReady)) return null;
    final usesRich = rich;
    if (usesRich) {
      _requestId = '${DateTime.now().microsecondsSinceEpoch}-${++_sequence}';
    } else {
      _legacyAction = command['action'] == 'read' ? 'text' : 'written';
    }
    final response = Completer<Map<String, Object?>?>();
    _response = response;
    try {
      await viewer.requestClipboard({
        ...command,
        if (usesRich) 'id': _requestId,
      });
      return await response.future.timeout(
        Duration(
          seconds: usesRich && command['revision'] != 'baseline' ? 65 : 3,
        ),
        onTimeout: () {
          // A legacy reply has no request ID. Stop using this channel after a
          // timeout so an old acknowledgement cannot trigger a later paste.
          if (!usesRich) _legacyReady = false;
          return null;
        },
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } finally {
      _response = null;
      _requestId = null;
      _legacyAction = null;
    }
  }

  Future<bool> _runManual(Future<bool> Function() run) async {
    if (!_active || _manual) return false;
    _manual = true;
    try {
      await _polling;
      return _active && await run();
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      _manual = false;
    }
  }

  /// [paste] is called only after the host has written the matching payload.
  Future<bool> pasteToRemote(void Function() paste) => _runManual(() async {
    final source = await ORRemoteViewer.localClipboardRead();
    if (source == null || !await _push(source) || !_active) return false;
    paste();
    return true;
  });

  /// Snapshot the host's revision before replaying Copy/Cut. Poll for a real
  /// change to handle apps that publish clipboard content asynchronously.
  Future<void> copyFromSelection(void Function() copy) async {
    var sent = false;
    await _runManual(() async {
      final baseline = rich
          ? await _request(const {'action': 'read', 'revision': 'baseline'})
          : null;
      final revision = baseline?['revision'];
      if (!_active) return false;
      copy();
      sent = true;
      if (revision is! String) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _apply(await _request(const {'action': 'read'}));
      }
      for (var attempt = 0; attempt < 12 && _active; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final result = await _request({'action': 'read', 'revision': revision});
        if (result?['action'] != 'unchanged') return _apply(result);
      }
      return false;
    });
    if (!sent && _active) copy();
  }

  void setSyncEnabled(bool enabled) {
    if (enabled == (_syncTimer != null) || (enabled && _closed)) return;
    _syncTimer?.cancel();
    _syncTimer = null;
    _syncGeneration++;
    _localRevision = null;
    _remoteRevision = null;
    _legacyBaselineSet = false;
    _legacyText = null;
    if (enabled) {
      _syncTimer = Timer.periodic(
        const Duration(milliseconds: 750),
        (_) => unawaited(sync()),
      );
      unawaited(sync());
    }
  }

  Future<void> sync() async {
    final generation = _syncGeneration;
    bool enabled() => _syncTimer != null && generation == _syncGeneration;
    if (!syncAvailable ||
        !_active ||
        !enabled() ||
        _manual ||
        _polling != null) {
      return;
    }
    final polling = _sync(enabled);
    _polling = polling;
    try {
      await polling;
    } on PlatformException {
      // The next revision can still be handled if the native clipboard was
      // temporarily busy or access was denied.
    } on MissingPluginException {
      // This viewer has no automatic clipboard adapter.
    } finally {
      _polling = null;
    }
  }

  Future<void> _sync(bool Function() enabled) async {
    final local = await ORRemoteViewer.localClipboardRevision();
    if (local == null || !_active || !enabled()) return;
    if (_localRevision != null && _localRevision != local) {
      final item = await ORRemoteViewer.localClipboardRead();
      if (!_active ||
          !enabled() ||
          local != await ORRemoteViewer.localClipboardRevision()) {
        return;
      }
      if (!_active || !enabled()) return;
      final command = item == null ? null : _writeCommand(item);
      final reply = command == null ? null : await _request(command);
      if (_active &&
          enabled() &&
          (command == null || _recordWrite(command, reply))) {
        _localRevision = local;
      }
      return;
    }
    _localRevision = local;
    final usesRich = rich;
    final reply = await _request({
      'action': 'read',
      if (usesRich) 'revision': _remoteRevision ?? 'baseline',
    });
    if (!_active || !enabled() || reply == null) return;
    if (!usesRich) {
      final text = reply['text'] as String?;
      if (!_legacyBaselineSet || text == null) {
        _legacyBaselineSet = true;
        _legacyText = text;
        return;
      }
      if (text == _legacyText) return;
    }
    if (local != await ORRemoteViewer.localClipboardRevision()) return;
    if (_active && enabled()) await _apply(reply, expectedLocal: local);
  }

  Map<String, Object?>? _writeCommand(Map<String, Object?> item) {
    if (rich) {
      return {
        'action': 'write',
        'format': item['format'],
        'data': item['data'],
      };
    }
    final data = item['data'];
    if (item['format'] != 'text/plain' ||
        data is! String ||
        data.length > 5464) {
      return null;
    }
    final bytes = base64Decode(data);
    if (bytes.isEmpty || bytes.length > 4096) return null;
    return {'action': 'write', 'text': utf8.decode(bytes)};
  }

  Future<bool> _push(Map<String, Object?> item) async {
    final command = _writeCommand(item);
    if (command == null) return false;
    return _recordWrite(command, await _request(command));
  }

  bool _recordWrite(Map<String, Object?> command, Map<String, Object?>? reply) {
    if (reply?['action'] != 'written') return false;
    final revision = reply?['revision'];
    if (revision is String) _remoteRevision = revision;
    final text = command['text'];
    if (text is String) {
      _legacyText = text;
      _legacyBaselineSet = true;
    }
    return true;
  }

  Future<bool> _apply(
    Map<String, Object?>? reply, {
    String? expectedLocal,
  }) async {
    if (!_active || reply == null) return false;
    final revision = reply['revision'];
    Map<String, Object?> item;
    if (reply['action'] == 'data') {
      item = reply;
    } else if (reply['action'] == 'text' && reply['text'] is String) {
      item = {
        'format': 'text/plain',
        'data': base64Encode(utf8.encode(reply['text'] as String)),
      };
    } else {
      if (revision is String) _remoteRevision = revision;
      return false;
    }
    final written = await ORRemoteViewer.localClipboardWrite({
      ...item,
      'expectedRevision': ?expectedLocal,
    });
    if (written != null) {
      _localRevision = written;
      if (revision is String) _remoteRevision = revision;
      if (reply['text'] case final String text) {
        _legacyText = text;
        _legacyBaselineSet = true;
      }
    }
    return written != null;
  }
}
