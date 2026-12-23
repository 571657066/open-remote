// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bundled font: weights render differently', () async {
    final loader = FontLoader(ORTextStyles.fontFamily);
    for (final w in ['Regular', 'Bold']) {
      final bytes = File('assets/fonts/HarmonyOS_SansSC_$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
    double width(FontWeight w) {
      final p = TextPainter(
        text: TextSpan(text: '远程控制 Remote', style: TextStyle(fontFamily: ORTextStyles.fontFamily, fontSize: 40, fontWeight: w)),
        textDirection: TextDirection.ltr,
      )..layout();
      return p.width;
    }
    final regular = width(FontWeight.w400), bold = width(FontWeight.w700);
    expect(bold, greaterThan(regular));
  });
}
