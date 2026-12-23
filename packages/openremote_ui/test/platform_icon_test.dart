// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'Linux paints a centered path and updates muted color in ${brightness.name}',
      (tester) async {
        final theme = ORTheme.build(brightness: brightness);
        final colors = theme.extension<ORColors>()!;
        for (final muted in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Center(
                child: ORPlatformIcon(
                  platform: ORDevicePlatform.linux,
                  size: 48,
                  muted: muted,
                ),
              ),
            ),
          );
          final tile = find.byType(ORPlatformIcon);
          final logo = find.descendant(
            of: tile,
            matching: find.byType(CustomPaint),
          );
          expect(tester.getCenter(logo), tester.getCenter(tile));
          expect(
            tester.getSize(logo),
            Size.square(48 * ORDevicePlatform.linux.glyphScale),
          );
          expect(
            logo,
            paints..path(color: muted ? colors.surface : Colors.white),
          );
        }
      },
    );
  }
}
