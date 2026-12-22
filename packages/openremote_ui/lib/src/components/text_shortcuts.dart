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
