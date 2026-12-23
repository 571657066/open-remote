// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openremote_app/strings.dart';

void main() {
  testWidgets('BlackHole open failure suggests checking pending permission dialogs', (tester) async {
    final platform = tester.binding.platformDispatcher;
    addTearDown(platform.clearLocaleTestValue);
    for (final language in ['zh', 'en']) {
      platform.localeTestValue = Locale(language);
      final message = S.ofSystem.microphoneError('virtual-device-failed');
      expect(message, contains('BlackHole 2ch'));
      expect(message, contains(language == 'zh' ? '被控 Mac' : 'remote Mac'));
      expect(message, contains(language == 'zh' ? '弹窗' : 'dialogs'));
      expect(S.ofSystem.microphoneError('no-virtual-device'), isNot(message));
    }
  });
}
