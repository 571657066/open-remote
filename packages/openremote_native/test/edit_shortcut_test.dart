// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_native/openremote_native.dart';

void main() {
  testWidgets('edit shortcuts from the host paste, select and cut in the focused field', (tester) async {
    String? clipboard = 'pasted';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          return {'text': clipboard};
        case 'Clipboard.setData':
          clipboard = (call.arguments as Map)['text'] as String?;
        case 'Clipboard.hasStrings':
          return {'value': clipboard != null};
      }
      return null;
    });
    final controller = TextEditingController(text: 'ab');
    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.pumpWidget(WidgetsApp(
      color: const Color(0xFF000000),
      builder: (context, _) => Directionality(
        textDirection: TextDirection.ltr,
        child: EditableText(
          controller: controller,
          focusNode: FocusNode(),
          autofocus: true,
          style: const TextStyle(),
          cursorColor: const Color(0xFF000000),
          backgroundCursorColor: const Color(0xFF000000),
        ),
      ),
    ));
    await tester.pump();

    expect(OpenRemoteNative.runEditShortcut('paste'), isTrue);
    await tester.pump();
    expect(controller.text, 'abpasted');

    expect(OpenRemoteNative.runEditShortcut('selectAll'), isTrue);
    await tester.pump();
    expect(controller.selection, const TextSelection(baseOffset: 0, extentOffset: 8));

    expect(OpenRemoteNative.runEditShortcut('cut'), isTrue);
    await tester.pump();
    expect((controller.text, clipboard), ('', 'abpasted'));

    expect(OpenRemoteNative.runEditShortcut('nonsense'), isFalse);
  });
}
