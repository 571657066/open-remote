// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets(
    'toolbar search keeps the standard and dense field heights intact',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ORTheme.build(brightness: Brightness.light),
          home: const Scaffold(
            body: Column(
              children: [
                ORTextField(),
                ORTextField(dense: true),
                ORTextField(toolbarSearch: true, prefixIcon: AppIcons.search),
              ],
            ),
          ),
        ),
      );
      final fields = find.byType(ORTextField);
      for (final index in [0, 1, 2]) {
        await tester.tap(fields.at(index));
        await tester.pumpAndSettle();
        expect(
          [for (var i = 0; i < 3; i++) tester.getSize(fields.at(i)).height],
          [38, 32, 30],
        );
      }
    },
  );
}
