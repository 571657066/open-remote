// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// ⌘V / ⌘C / ⌘X / ⌘A / ⌘Z in text fields on macOS.
///
/// Flutter leaves these to the native Edit menu on macOS, which only works
/// when the menu's `paste:` reaches the text input view. Handling them in
/// the framework (as on the other platforms) makes them work everywhere.
/// Put it below the app's [WidgetsApp] (e.g. in `MaterialApp.builder`) so
/// it wins over the framework's macOS defaults.
class ORTextEditingShortcuts extends StatelessWidget {
  const ORTextEditingShortcuts({super.key, required this.child});
  final Widget child;

  static const _cause = SelectionChangedCause.keyboard;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return child;
    return Shortcuts(
      debugLabel: 'ORTextEditingShortcuts',
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.keyV, meta: true): PasteTextIntent(_cause),
        SingleActivator(LogicalKeyboardKey.keyC, meta: true): CopySelectionTextIntent.copy,
        SingleActivator(LogicalKeyboardKey.keyX, meta: true): CopySelectionTextIntent.cut(_cause),
        SingleActivator(LogicalKeyboardKey.keyA, meta: true): SelectAllTextIntent(_cause),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true): UndoTextIntent(_cause),
        SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): RedoTextIntent(_cause),
      },
      child: child,
    );
  }
}
