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
import 'dart:math';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_native/openremote_native.dart';
import 'package:openremote_ui/openremote_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../process_session_window.dart';
import '../../strings.dart';
import 'remote_models.dart';

class _SavedUnlock {
  const _SavedUnlock(
    this.slot,
    this.principal,
    this.method,
    this.verify,
    this.suspended,
  );

  final String slot, principal, method;
  final bool verify, suspended;

  static _SavedUnlock? parse(String? value) {
    if (value == null) return null;
    try {
      final data = jsonDecode(value);
      if (data case {
        'slot': final String slot,
        'principal': final String principal,
        'method': final String method,
        'verify': final bool verify,
        'suspended': final bool suspended,
      }) {
        return _SavedUnlock(slot, principal, method, verify, suspended);
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String encode() => jsonEncode({
    'slot': slot,
    'principal': principal,
    'method': method,
    'verify': verify,
    'suspended': suspended,
  });
}

class SessionUnlock extends ChangeNotifier {
  SessionUnlock(
    RemoteTarget? target, {
    required this.deviceName,
    required this.strings,
  }) : _key = _credentialKey(target),
       _secureOrigin = _trustedOrigin(target?.server),
       platform = target?.platform;

  static const _channel = MethodChannel('openremote_native/remote');
  static final _random = Random.secure();
  static final _controls = RegExp(r'[\u0000-\u001f\u007f-\u009f]');
  static final _preferences = SharedPreferencesAsync();

  static Future<String?> _readPreference(String key) async {
    final child = ProcessSessionWindows.child;
    if (child == null) return _preferences.getString(key);
    return await child.preference('unlock.read', key) as String?;
  }

  static Future<void> _writePreference(String key, String value) async {
    final child = ProcessSessionWindows.child;
    if (child == null) return _preferences.setString(key, value);
    await child.preference('unlock.write', key, value);
  }

  static Future<void> _removePreference(String key) async {
    final child = ProcessSessionWindows.child;
    if (child == null) return _preferences.remove(key);
    await child.preference('unlock.remove', key);
  }

  final String? _key, platform;
  final bool _secureOrigin;
  final String deviceName;
  S strings;
  ORRemoteViewer? _viewer;
  Completer<Map<Object?, Object?>>? _pending;
  String? _pendingId;
  _SavedUnlock? _saved;
  bool _connected = false;
  bool _startup = false;
  bool _disposed = false;
  bool _managing = false;
  bool _localLoaded = false;
  Future<void> _localChanges = Future.value();
  bool busy = false;
  bool biometrics = false;
  String? status;

  bool get applicable => _key != null;
  bool get canUse => applicable && _secureOrigin && _connected;
  bool get configured => _saved != null;
  bool get verification => _saved?.verify == true;
  bool get needsTest => _saved?.suspended == true || status == 'changed';
  bool get offersVerification =>
      !kIsWeb &&
      const {
        TargetPlatform.macOS,
        TargetPlatform.iOS,
        TargetPlatform.android,
      }.contains(defaultTargetPlatform);

  static bool _trustedOrigin(String? value) {
    final uri = value == null ? null : Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                const {'127.0.0.1', '::1'}.contains(uri.host)));
  }

  static String? _credentialKey(RemoteTarget? target) {
    if (target == null ||
        target.isAssist ||
        target.target.isEmpty ||
        target.unlockOwner == null ||
        !ORRemote.supportsHostPlatform(target.platform ?? '')) {
      return null;
    }
    final server = Uri.tryParse(target.server);
    if (server == null || !server.hasAuthority) return null;
    final identity = [server.toString(), target.unlockOwner, target.target];
    return 'remote.unlock.v1.${base64Url.encode(utf8.encode(jsonEncode(identity)))}';
  }

  static String _id() {
    String hex(int count) => List.generate(
      count,
      (_) => _random.nextInt(16).toRadixString(16),
    ).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-${(8 + _random.nextInt(4)).toRadixString(16)}${hex(3)}-${hex(12)}';
  }

  static bool validSecret(String secret) =>
      secret.isNotEmpty &&
      utf8.encode(secret).length <= 384 &&
      !_controls.hasMatch(secret);

  bool _active(ORRemoteViewer? viewer) =>
      !_disposed && identical(_viewer, viewer);
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void bind(ORRemoteViewer? viewer) {
    if (_disposed || identical(_viewer, viewer)) return;
    _viewer = viewer;
    _connected = _startup = false;
    busy = false;
    _pending?.complete(const {'status': 'unavailable'});
    _pending = null;
    _pendingId = null;
    if (applicable) scheduleMicrotask(_notify);
  }

  bool receive(ORRemoteViewer? viewer, Map<String, Object?> event) {
    final kind = event['kind'];
    if (kind != 'unlock-ready' && kind != 'unlock-result') {
      if (_active(viewer) && (kind == 'ended' || kind == 'error')) bind(null);
      return false;
    }
    if (!applicable || !_secureOrigin || viewer == null || !_active(viewer)) {
      return true;
    }
    if (kind == 'unlock-ready' && !_startup) {
      _startup = _connected = true;
      unawaited(_loadAndUnlock(viewer));
    } else if (event['unlock'] case final Map<Object?, Object?> result
        when _pending != null && result['id'] == _pendingId) {
      final pending = _pending!;
      _pending = null;
      _pendingId = null;
      pending.complete(result);
    }
    return true;
  }

  Future<T> _localChange<T>(Future<T> Function() change) {
    final next = _localChanges.then((_) => change());
    _localChanges = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _loadLocal() => _localChange(() async {
    if (_key == null || _disposed) return;
    final saved = _SavedUnlock.parse(await _readPreference(_key));
    await _settleVaultWrite(saved);
    final available = await _vault<bool>('Biometrics') == true;
    if (_disposed) return;
    _saved = saved;
    biometrics = available;
    _localLoaded = true;
  });

  Future<void> _loadAndUnlock(ORRemoteViewer viewer) async {
    busy = true;
    status = null;
    _notify();
    try {
      await _loadLocal();
      if (!_active(viewer)) return;
      final saved = _saved;
      if (saved != null && !saved.suspended) {
        final outcome = await _useSaved(viewer, saved, startup: true);
        if (_active(viewer)) status = outcome;
      }
    } on PlatformException {
      if (_active(viewer)) status = 'vault-unavailable';
    } finally {
      if (_active(viewer)) {
        busy = false;
        _notify();
      }
    }
  }

  Future<T?> _vault<T>(
    String action, {
    _SavedUnlock? config,
    String? secret,
  }) async {
    try {
      final s = strings;
      return await _channel.invokeMethod<T>('unlockVault$action', {
        if (config != null) 'slot': config.slot,
        if (config != null) 'verify': config.verify,
        'secret': ?secret,
        'prompt': s.unlockAuthentication(deviceName),
        'cancel': s.cancel,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<Map<Object?, Object?>> _request(
    ORRemoteViewer viewer,
    String action, {
    String? principal,
    String? method,
    String? ticket,
    String? secret,
  }) async {
    if (!_active(viewer) || !_connected || _pending != null) {
      return const {'status': 'unavailable'};
    }
    final id = _id();
    final pending = _pending = Completer<Map<Object?, Object?>>();
    _pendingId = id;
    try {
      await viewer.unlockRequest({
        'id': id,
        'action': action,
        'principal': ?principal,
        'method': ?method,
        'ticket': ?ticket,
        'secret': ?secret,
      });
      return await pending.future.timeout(
        action == 'state'
            ? const Duration(seconds: 3)
            : const Duration(seconds: 24),
        onTimeout: () => {
          'status': action == 'state' ? 'unavailable' : 'timeout',
        },
      );
    } on PlatformException {
      return const {'status': 'unavailable'};
    } on MissingPluginException {
      return const {'status': 'unavailable'};
    } finally {
      if (identical(_pending, pending)) {
        _pending = null;
        _pendingId = null;
      }
    }
  }

  Future<Map<Object?, Object?>> _state(ORRemoteViewer viewer) async {
    for (var attempt = 0; ; attempt++) {
      final result = await _request(viewer, 'state');
      if (!_active(viewer) || attempt >= 5 || result['status'] != 'busy') {
        return result;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  Future<String> _useSaved(
    ORRemoteViewer viewer,
    _SavedUnlock config, {
    bool startup = false,
  }) async {
    final state = await _state(viewer);
    final current = state['status'] as String? ?? 'unavailable';
    if ((current == 'locked' || current == 'unlocked') &&
        (state['principal'] != config.principal ||
            state['platform'] != platform)) {
      return 'changed';
    }
    if (current != 'locked') {
      return startup && current == 'unlocked' ? 'ready' : current;
    }
    final ticket = state['ticket'];
    if (ticket is! String) return 'unavailable';
    final secret = await _vault<String>('Read', config: config);
    if (!_active(viewer)) return 'unavailable';
    if (secret == null) {
      return config.verify ? 'verification-incomplete' : 'vault-unavailable';
    }
    // A dropped connection can hide a failed attempt. Persist the marker
    // first so a reconnect or process restart cannot submit it again.
    final suspended = _SavedUnlock(
      config.slot,
      config.principal,
      config.method,
      config.verify,
      true,
    );
    final marked = await _localChange(() async {
      if (!_active(viewer) ||
          _saved?.slot != config.slot ||
          _saved?.suspended == true) {
        return false;
      }
      await _writePreference(_key!, suspended.encode());
      _saved = suspended;
      return true;
    });
    if (!marked) return 'unavailable';
    final result = await _request(
      viewer,
      'unlock',
      method: config.method,
      principal: config.principal,
      ticket: ticket,
      secret: secret,
    );
    final outcome = result['status'] as String? ?? 'unavailable';
    if (const {
      'success',
      'already-unlocked',
      'busy',
      'unsupported',
    }.contains(outcome)) {
      await _localChange(() async {
        if (_saved?.slot != config.slot) return;
        await _writePreference(_key!, config.encode());
        _saved = config;
      });
    }
    return outcome;
  }

  Future<void> _operation(
    Future<String> Function(ORRemoteViewer) operation,
  ) async {
    final viewer = _viewer;
    if (viewer == null || !canUse || busy) return;
    busy = true;
    status = null;
    _notify();
    try {
      final result = await operation(viewer);
      if (_active(viewer)) status = result;
    } on PlatformException {
      if (_active(viewer)) status = 'vault-unavailable';
    } finally {
      if (_active(viewer)) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> unlockNow() => _operation((viewer) async {
    final saved = _saved;
    if (saved == null || needsTest) return 'changed';
    return _useSaved(viewer, saved);
  });

  String get _vaultWriteKey => '${_key!}.vaultWrite';

  // Preferences store only the local vault references. Recover a partially
  // written credential after a crash, without unlocking or reading the vault.
  Future<bool> _settleVaultWrite(_SavedUnlock? active) async {
    final pending = await _readPreference(_vaultWriteKey);
    if (pending == null) return true;
    Object? journal;
    try {
      journal = jsonDecode(pending);
    } on FormatException {
      journal = null;
    }
    if (journal case [final String next, final String? previous]) {
      final candidate = _SavedUnlock.parse(next);
      final prior = _SavedUnlock.parse(previous);
      final discarded = active?.slot == candidate?.slot ? prior : candidate;
      if (discarded != null &&
          await _vault<bool>('Delete', config: discarded) != true) {
        return false;
      }
    }
    await _removePreference(_vaultWriteKey);
    return true;
  }

  Future<bool> _save(
    _SavedUnlock config,
    String secret,
    ORRemoteViewer viewer,
  ) => _localChange(() async {
    if (!_active(viewer)) return false;
    final old = _saved;
    if (!await _settleVaultWrite(old)) return false;
    await _writePreference(
      _vaultWriteKey,
      jsonEncode([config.encode(), old?.encode()]),
    );
    if (await _vault<bool>('Write', config: config, secret: secret) != true ||
        !_active(viewer)) {
      await _settleVaultWrite(old);
      return false;
    }
    try {
      await _writePreference(_key!, config.encode());
    } on PlatformException {
      await _settleVaultWrite(old);
      return false;
    }
    _saved = config;
    await _settleVaultWrite(config);
    return true;
  });

  Future<void> test(String method, String secret, bool verify) => _operation((
    viewer,
  ) async {
    if (!validSecret(secret)) return 'invalid';
    final state = await _state(viewer);
    if (!_active(viewer)) return 'unavailable';
    final lockState = state['status'];
    if (lockState != 'unlocked' && lockState != 'locked') {
      return lockState as String? ?? 'unavailable';
    }
    if (state
        case {
          'ticket': final String ticket,
          'principal': final String principal,
          'platform': final String os,
        }
        when os == platform) {
      final result = await _request(
        viewer,
        lockState == 'unlocked' ? 'test' : 'unlock',
        method: method,
        secret: secret,
        ticket: ticket,
        principal: principal,
      );
      if (result['status'] != 'success') {
        return result['status'] as String? ?? 'unavailable';
      }
      if (!_active(viewer)) return 'unavailable';
      final saved = _SavedUnlock(_id(), principal, method, verify, false);
      return await _save(saved, secret, viewer) ? 'saved' : 'vault-unavailable';
    }
    return 'unsupported';
  });

  Future<void> changeVerification(bool verify) => _operation((viewer) async {
    final old = _saved;
    if (old == null || old.verify == verify) return 'ready';
    final secret = await _vault<String>('Read', config: old);
    if (secret == null) {
      return old.verify ? 'verification-incomplete' : 'vault-unavailable';
    }
    if (!_active(viewer)) return 'unavailable';
    final saved = _SavedUnlock(
      _id(),
      old.principal,
      old.method,
      verify,
      old.suspended,
    );
    return await _save(saved, secret, viewer) ? 'ready' : 'vault-unavailable';
  });

  Future<void> remove() async {
    final saved = _saved;
    if (saved == null || busy || _disposed) return;
    busy = true;
    _notify();
    try {
      status = await _localChange(() async {
        if (!await _settleVaultWrite(saved) ||
            await _vault<bool>('Delete', config: saved) != true) {
          return 'vault-unavailable';
        }
        _saved = null;
        await _removePreference(_key!);
        return 'removed';
      });
    } on PlatformException {
      status = 'vault-unavailable';
    } finally {
      busy = false;
      _notify();
    }
  }

  String label(S s) {
    if (busy) return s.unlockWorking;
    if (status == 'unsupported') return s.unsupportedOnRemote;
    if (!_secureOrigin) return s.unlockNeedsSecureServer;
    if (!canUse) return s.unlockUnavailable;
    if (needsTest) return s.unlockRetest;
    return configured ? s.twoFactorOn : s.twoFactorOff;
  }

  String verificationLabel(S s) {
    if (!_localLoaded) return s.twoFactorHint;
    if (!biometrics) return s.unlockBiometricsUnavailable;
    if (!configured) return s.unlockVerificationNeedsSetup;
    return verification ? s.twoFactorOn : s.twoFactorOff;
  }

  String? message(S s) => switch (status) {
    'success' => s.unlockComplete,
    'saved' => s.unlockSaved,
    'removed' => s.unlockRemoved,
    'locked' || 'already-locked' => s.unlockManualBeforeTest,
    'unlocked' || 'already-unlocked' => s.unlockAlready,
    'changed' => s.unlockChanged,
    'unsupported' => s.unsupportedOnRemote,
    'manual' =>
      platform == 'windows' ? s.unlockWindowsSignInHint : s.unlockManual,
    'timeout' => s.unlockTimedOut,
    'vault-unavailable' => s.unlockStoreFailed,
    'verification-incomplete' => s.unlockVerificationIncomplete,
    'unavailable' || 'busy' => s.unlockUnavailable,
    _ => null,
  };

  Future<void> show(BuildContext context) async {
    if (_managing || _disposed) return;
    _managing = true;
    try {
      if (!_localLoaded && !busy) {
        try {
          await _loadLocal();
        } on PlatformException {
          status = 'vault-unavailable';
        }
      }
      if (!context.mounted || _disposed) return;
      await showOUDialog<void>(
        context,
        barrierDismissible: false,
        builder: (_) => _UnlockDialog(unlock: this),
      );
    } finally {
      _managing = false;
    }
  }

  @override
  void dispose() {
    bind(null);
    _disposed = true;
    super.dispose();
  }
}

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog({required this.unlock});
  final SessionUnlock unlock;

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final _secret = TextEditingController();
  late bool _editing = !widget.unlock.configured;
  bool? _selectedVerification;
  late String _method = widget.unlock.platform == 'windows'
      ? 'pin'
      : 'password';

  bool get _verify =>
      _selectedVerification ??
      (widget.unlock.configured
          ? widget.unlock.verification
          : widget.unlock.biometrics);

  @override
  void dispose() {
    _secret.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    final secret = _secret.text;
    _secret.clear();
    await widget.unlock.test(_method, secret, _verify);
    if (mounted && widget.unlock.status == 'saved') {
      setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final unlock = widget.unlock;
    return ListenableBuilder(
      listenable: unlock,
      builder: (context, _) {
        final working = unlock.busy;
        final editing = _editing && unlock.canUse;
        final message = unlock.message(s);
        return PopScope(
          canPop: !working,
          child: ORDialog(
            title: s.autoUnlock,
            showClose: !working,
            closeTooltip: s.close,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: ORSpace.sm,
              children: [
                Text(unlock.deviceName, style: context.or.text.bodyStrong),
                Text(editing ? s.unlockSetupHint : unlock.label(s)),
                if (message != null)
                  Text(message, style: context.or.text.caption),
                if (editing) ...[
                  if (unlock.platform == 'windows')
                    ORSegmented<String>(
                      value: _method,
                      segments: [
                        ORSegment(value: 'pin', label: s.unlockWindowsPin),
                        ORSegment(value: 'password', label: s.unlockPassword),
                      ],
                      onChanged: (value) {
                        if (!working) {
                          setState(() {
                            _method = value;
                            _secret.clear();
                          });
                        }
                      },
                    ),
                  TextField(
                    controller: _secret,
                    enabled: !working,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    autofillHints: const [],
                    decoration: InputDecoration(
                      labelText: _method == 'pin'
                          ? s.unlockWindowsPin
                          : s.unlockPassword,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
                if (unlock.biometrics && (editing || unlock.configured))
                  Row(
                    children: [
                      Expanded(child: Text(s.unlockVerifyLocal)),
                      ORSwitch(
                        value: editing ? _verify : unlock.verification,
                        onChanged: working || !unlock.canUse
                            ? null
                            : (value) {
                                if (editing) {
                                  setState(() => _selectedVerification = value);
                                } else {
                                  unawaited(unlock.changeVerification(value));
                                }
                              },
                      ),
                    ],
                  ),
                if (unlock.offersVerification && unlock._localLoaded && !unlock.biometrics)
                  Text(
                    s.unlockBiometricsUnavailable,
                    style: context.or.text.caption,
                  ),
                if (editing)
                  ORButton(
                    label: s.unlockTest,
                    onPressed:
                        working || !SessionUnlock.validSecret(_secret.text)
                        ? null
                        : _test,
                  ),
                if (unlock.configured && !editing) ...[
                  ORButton(
                    label: s.unlockNow,
                    onPressed: working || !unlock.canUse || unlock.needsTest
                        ? null
                        : unlock.unlockNow,
                  ),
                  ORButton(
                    label: s.unlockRetest,
                    variant: ORButtonVariant.secondary,
                    onPressed: working || !unlock.canUse
                        ? null
                        : () {
                            setState(() {
                              _editing = true;
                              _selectedVerification = unlock.verification;
                            });
                          },
                  ),
                  ORButton(
                    label: s.unlockDelete,
                    variant: ORButtonVariant.ghost,
                    onPressed: working
                        ? null
                        : () async {
                            await unlock.remove();
                            if (mounted && !unlock.configured) {
                              setState(() {
                                _editing = true;
                                _selectedVerification = null;
                              });
                            }
                          },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
