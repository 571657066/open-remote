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

import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/process_session_window.dart';

void main() {
  test('one launch and one handoff even while worker is starting', () async {
    final ready = Completer<int>();
    var launches = 0;
    final reserve = SessionWindowReserve<int>(() {
      launches++;
      return ready.future;
    }, (_) => fail('disposed adopted worker'));
    reserve.prepare();
    reserve.prepare();
    final claim = reserve.take();
    expect(await reserve.take(), isNull);
    ready.complete(42);
    expect(await claim, 42);
    expect(launches, 1);
  });

  testWidgets('expires even if the launch completes late', (tester) async {
    final ready = Completer<int>();
    final disposed = <int>[];
    final reserve = SessionWindowReserve<int>(() => ready.future, disposed.add);
    reserve.prepare();
    reserve.lastSessionClosed();
    await tester.pump(const Duration(seconds: 5));
    ready.complete(77);
    await tester.pump();
    expect(disposed, [77]);
    expect(await reserve.take(), isNull);
  });

  testWidgets('active window keeps spare past bootstrap timeout', (tester) async {
    final reserve = SessionWindowReserve<int>(
      () async => 42,
      (_) => fail('premature disposal'),
    );
    reserve.prepare();
    await tester.pump(const Duration(minutes: 1));
    reserve.lastSessionClosed();
    await tester.pump(const Duration(seconds: 2));
    expect(await reserve.take(), 42);
    await tester.pump(const Duration(seconds: 4));
  });

  test('failed warmup falls back to a fresh launch', () async {
    final reserve = SessionWindowReserve<int>(
      () => throw StateError('failed launch'),
      (_) => fail('disposed a nonexistent worker'),
    );
    reserve.prepare();
    expect(await reserve.take(), isNull);
  });
}
