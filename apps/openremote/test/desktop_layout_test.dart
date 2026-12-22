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

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/pages/session/desktop_layout.dart';

import 'package:openremote_app/pages/session/session_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:ui';
import 'dart:async';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('restore the saved tabs for the same host, never another account or assistance session', () async {
    SharedPreferences.setMockInitialValues({});
    SessionPreferences prefs(SessionPreferenceHost host) =>
        SessionPreferences('desktop', host);
    const host = SessionPreferenceHost.device('server', 'desktop-a');
    final original = prefs(host);
    await original.load();
    original.write('displayWindows', '0,2');
    await Future<void>.delayed(Duration.zero);
    final restored = prefs(host);
    await restored.load();
    expect(restored.windowKey, original.windowKey);
    expect(restored.read<String>('displayWindows'), '0,2');
    for (final other in [
      const SessionPreferenceHost.device('server', 'desktop-b'),
      const SessionPreferenceHost.device('other-server', 'desktop-a'),
      const SessionPreferenceHost.assist('server', 'desktop-a'),
    ]) {
      final next = prefs(other);
      await next.load();
      expect(next.windowKey, isNot(original.windowKey));
      expect(next.read<String>('displayWindows'), isNull);
    }
  });
  test('tear out the active screen, dock one without disturbing others', () {
    final state = DesktopLayout()..sync(['a', 'b', 'c'], 'a');
    expect(state.detach('a'), isTrue);
    expect(state.selected, 'b');
    expect(state.detach('c'), isTrue);
    expect(state.detach('b'), isFalse);
    expect(state.dock('a'), isTrue);
    expect(state.outside, {'c'});
    expect(state.dock('a'), isFalse);
    expect(state.selected, 'b');
    expect(
      DesktopLayout.shouldDetach(
        const Rect.fromLTWH(0, 0, 600, 300),
        const Offset(500, -12),
      ),
      isTrue,
    );
  });
  test('device snapshot restores positions after connector renumbering', () {
    final original = DesktopLayout()
      ..sync(['a', 'b', 'c'], 'b')
      ..detach('b');
    final next = DesktopLayout()
      ..sync(['d', 'e', 'f'], 'e')
      ..restore(original.snapshot);
    expect(next.outside, {'e'});
    expect(next.selected, 'd');
    next.separate();
    expect(next.outside, {'e', 'f'});
    next.sync(['e'], 'e');
    expect(next.outside, isEmpty);
    expect(next.selected, 'e');
  });
  test('damaged saved layout cannot detach every display', () {
    final state = DesktopLayout()..sync(['a', 'b', 'c'], 'a');
    state.restore('bad,-1,99,0,0,1,2');
    expect(state.outside, {'a', 'b'});
    expect(state.selected, 'c');
    expect(state.snapshot, '0,1');
  });

  test('unplugging every display clears stale selections before reconnect', () {
    final state = DesktopLayout()..sync(['a', 'b'], 'a');
    state.detach('b');
    state.sync([], null);
    expect(state.selected, isNull);
    expect(state.outside, isEmpty);
    state.sync(['b'], 'b');
    expect(state.selected, 'b');
    expect(state.outside, isEmpty);
  });

  test('a failed close prompt allows a later close request', () async {
    final guard = SessionCloseGuard();
    await expectLater(
      guard.request(() async => throw StateError('prompt closed')),
      throwsStateError,
    );
    expect(guard.accepted, isFalse);
    expect(await guard.request(() async => true), isTrue);
  });

  test(
    'main close asks once, can cancel and retry, then permits teardown',
    () async {
      final guard = SessionCloseGuard();
      final answer = Completer<bool>();
      final first = guard.request(() => answer.future);
      expect(await guard.request(() async => true), isFalse);
      answer.complete(false);
      expect(await first, isFalse);
      expect(await guard.request(() async => true), isTrue);
      expect(await guard.request(() async => false), isTrue);
    },
  );
}
