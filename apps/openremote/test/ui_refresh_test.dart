// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/ui_refresh.dart';

void main() {
  testWidgets('activity extends a single vote and background releases it', (
    tester,
  ) async {
    final votes = <int>[];
    final ui = UiRefresh(votes.add);
    ui.activity();
    await tester.pump(const Duration(seconds: 1));
    ui.activity();
    await tester.pump(const Duration(seconds: 1));
    expect(votes, [greaterThanOrEqualTo(120)]);
    await tester.pump(const Duration(milliseconds: 500));
    expect(votes.last, 0);
    ui.activity();
    ui.didChangeAppLifecycleState(AppLifecycleState.paused);
    ui.activity();
    expect(votes, [isPositive, 0, isPositive, 0]);
  });

  testWidgets('no late reset or UI vote while a session owns the window', (
    tester,
  ) async {
    final votes = <int>[];
    final ui = UiRefresh(votes.add);
    ui.activity();
    ui.enterSession();
    ui.enterSession();
    ui.leaveSession();
    ui.activity();
    await tester.pump(const Duration(seconds: 2));
    expect(votes, [isPositive, 0]);
    ui.leaveSession();
    ui.activity();
    await tester.pump(const Duration(seconds: 2));
    expect(votes, [isPositive, 0, isPositive, 0]);
  });
}
