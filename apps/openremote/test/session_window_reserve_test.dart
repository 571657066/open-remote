// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
