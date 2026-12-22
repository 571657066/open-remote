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

extension TerminalHost on AppState {
  IncomingRequest? get incomingTerminal =>
      _terminalRequests.values.firstOrNull?.request;

  Future<bool> requestTerminalAccess(
    String id,
    Map<String, Object?> event, {
    bool local = false,
  }) {
    final source = event['source'];
    if (id.isEmpty ||
        _terminalRequests.containsKey(id) ||
        event['kind'] != 'request' ||
        event['assist'] == true ||
        source is! String ||
        source.isEmpty ||
        source == client.device?.id) {
      return Future.value(false);
    }
    if (HostService.terminal.canAccept(event, local: local)) {
      return Future.value(true);
    }
    // Older helpers do not report a binding. Keep approval scoped to the
    // original request so a late answer cannot authorize the next session.
    final peer = event['requester'] as Map?;
    final name = peer?['name'] as String?;
    final request = IncomingRequest(
      terminalId: id,
      local: local,
      name: name == null || name.isEmpty ? source : name,
      platform: peer?['platform'] as String? ?? '',
      control: false,
    );
    final answer = Completer<bool>();
    _set(() => _terminalRequests[id] = (request: request, answer: answer));
    return answer.future;
  }

  void _cancelTerminalRequests([String? id]) {
    final ids = id == null
        ? _terminalRequests.keys.where((k) => !k.startsWith('lan:')).toList()
        : [id];
    for (final key in ids) {
      final pending = _terminalRequests.remove(key);
      if (pending == null) continue;
      pending.answer.complete(false);
    }
    if (ids.isNotEmpty) _notify();
  }

  void _showTerminals() {
    final text = _terminalPeers.values.join('、');
    final channel = localPlatform() == 'macos'
        ? 'openremote/macos_app'
        : 'openremote_native';
    MethodChannel(channel).invokeMethod<void>('terminalPeers', text).ignore();
  }

  void _stopTerminal() {
    _terminalEpoch++;
    _terminalHost?.stop();
    _terminalHost = null;
    _cancelTerminalRequests();
    _terminalRetry?.cancel();
    _terminalFailures = 0;
    if (_terminalPeers.isNotEmpty) {
      _terminalPeers.removeWhere((id, _) => !id.startsWith('lan:'));
      _showTerminals();
    }
  }

  void _scheduleTerminal(int epoch) {
    if (!_hostWanted || epoch != _terminalEpoch) return;
    _terminalRetry?.cancel();
    final delay = 1 << min(_terminalFailures++, 5);
    _terminalRetry = Timer(Duration(seconds: delay), () => _startTerminal());
  }

  // The broker verifies both devices and their account before the host
  // acknowledges a terminal channel. Never consult a per-device trust cache.
  Future<void> _startTerminal() async {
    final session = client.session,
        device = client.device,
        server = client.server;
    final platform = localPlatform();
    if (!_hostWanted ||
        _terminalHost != null ||
        session == null ||
        device == null ||
        server == null ||
        !{'macos', 'windows', 'linux'}.contains(platform)) {
      return;
    }
    final epoch = ++_terminalEpoch;
    late final FilesProcess host;
    try {
      host = await FilesProcess.start('terminal-host', server.toString());
    } on FileHelperUnavailable {
      return;
    } catch (_) {
      _scheduleTerminal(epoch);
      return;
    }
    if (epoch != _terminalEpoch ||
        !_hostWanted ||
        client.session?.token != session.token) {
      host.stop();
      return;
    }
    _terminalHost = host;
    void ended() {
      if (_terminalHost != host) return;
      _terminalHost = null;
      _cancelTerminalRequests();
      host.stop();
      if (_terminalPeers.isNotEmpty) {
        _terminalPeers.removeWhere((id, _) => !id.startsWith('lan:'));
        _showTerminals();
      }
      _scheduleTerminal(epoch);
    }

    host.events.listen(
      (event) {
        if (_terminalHost != host) return;
        final id = event['id'] as String? ?? '';
        switch (event['kind']) {
          case 'ready':
            _terminalFailures = 0;
          case 'request':
            final prompt = requestTerminalAccess(id, event);
            unawaited(
              prompt.then((allow) {
                if (_terminalHost == host && epoch == _terminalEpoch) {
                  host.send({'kind': 'decision', 'id': id, 'allow': allow});
                }
              }),
            );
          case 'connected':
            final name = (event['requester'] as Map?)?['name'] as String?;
            _terminalPeers[id] = name != null && name.isNotEmpty
                ? name
                : event['source'] as String;
            _showTerminals();
          case 'left':
            if (_terminalRequests.containsKey(id)) _cancelTerminalRequests(id);
            if (_terminalPeers.remove(id) != null) _showTerminals();
        }
      },
      onDone: ended,
      onError: (Object _) => ended(),
      cancelOnError: true,
    );
    host.send({
      'token': session.token,
      'user': session.user,
      'device': {
        'id': device.id,
        'name': device.name,
        'platform': platform,
        'accepts': true,
      },
    });
  }
}
