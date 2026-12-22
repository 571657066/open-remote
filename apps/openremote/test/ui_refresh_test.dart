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
