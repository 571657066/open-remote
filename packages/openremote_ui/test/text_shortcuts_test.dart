// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_ui/openremote_ui.dart';

void main() {
  testWidgets('macOS: ⌘V pastes and ⌘A selects in text fields', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'pasted'};
      if (call.method == 'Clipboard.hasStrings') return {'value': true};
      return null;
    });
    final controller = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => ORTextEditingShortcuts(child: child!),
      home: Scaffold(body: TextField(controller: controller, autofocus: true)),
    ));
    await tester.pump();
    // The framework's macOS defaults hand these keys to the native menu; the
    // app maps them itself. (The test binding pastes either way, so check
    // the mapping directly as well as the behaviour.)
    final shortcuts = tester.widget<Shortcuts>(
        find.byWidgetPredicate((w) => w is Shortcuts && w.debugLabel == 'ORTextEditingShortcuts'));
    expect(shortcuts.shortcuts[const SingleActivator(LogicalKeyboardKey.keyV, meta: true)], isA<PasteTextIntent>());
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(controller.text, 'pasted');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(controller.selection, const TextSelection(baseOffset: 0, extentOffset: 6));
  });

  testWidgets('other platforms keep the framework defaults', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(const ORTextEditingShortcuts(child: SizedBox()));
    expect(find.byType(Shortcuts), findsNothing);
  });
}
